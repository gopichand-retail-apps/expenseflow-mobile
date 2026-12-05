"""Exercise EF-A on a fresh debug install on the dedicated ExpenseFlow AVD."""

import argparse
import os
from pathlib import Path
import re
import sqlite3
import subprocess
import time
from xml.etree import ElementTree

AVD = "ExpenseFlow_EFA_API35"
PACKAGE = "com.gopichandretailapps.expenseflow.it"
BOOK_NAME = "Synthetic Corner Shop"
CATEGORY = "Supplies"
MERCHANT = "Synthetic Paper Co"
DATE = "2026-11-27"
APP_PACKAGE = object()


class Device:
    def __init__(self, serial, *, package=PACKAGE, avd=AVD):
        root = Path(os.environ.get("ANDROID_HOME") or os.environ["ANDROID_SDK_ROOT"])
        adb = [str(root / "platform-tools" / "adb.exe")]
        if server_port := os.environ.get("ANDROID_ADB_SERVER_PORT"):
            adb.extend(["-P", server_port])
        self.command = [*adb, "-s", serial]
        self.package = package
        console = (f"emulator-{int(serial.split(':')[1]) - 1}"
                   if serial.startswith("127.0.0.1:") else serial)
        avd_name = subprocess.check_output([*adb, "-s", console, "emu", "avd", "name"],
                                           text=True, timeout=10)
        if avd_name.splitlines()[0].strip() != avd:
            raise RuntimeError("Selected emulator is not the ExpenseFlow test AVD")

    def adb(self, *args, binary=False, timeout=45):
        result = subprocess.run(
            [*self.command, *args], capture_output=True, check=True, timeout=timeout,
        )
        return result.stdout if binary else result.stdout.decode("utf-8", errors="replace")

    def shell(self, *args):
        return self.adb("shell", *args)

    def assert_airplane(self):
        assert self.shell("settings", "get", "global", "airplane_mode_on").strip() == "1"
        assert "Wifi is disabled" in self.shell("cmd", "wifi", "status")

    def start(self):
        result = self.shell("am", "start", "-W", "-n",
                            f"{self.package}/com.gopichandretailapps.expenseflow.MainActivity")
        assert "Status: ok" in result or "Status: timeout" in result, result

    def ui(self, package=APP_PACKAGE):
        if package is APP_PACKAGE:
            package = self.package
        path = "/data/local/tmp/expenseflow-qa-ui.xml"
        try:
            if "dumped to:" not in self.shell("uiautomator", "dump", path):
                return []
        except subprocess.CalledProcessError as error:
            if error.returncode not in (1, 137):
                raise
            return []
        try:
            dump = self.adb("exec-out", "cat", path)
        finally:
            self.shell("rm", "-f", path)
        start = dump.find("<?xml")
        end = dump.find("</hierarchy>")
        if start < 0 or end < 0:
            return []
        return [
            node.attrib
            for node in ElementTree.fromstring(dump[start:end + len("</hierarchy>")]).iter("node")
            if package is None or node.get("package") == package
        ]

    def find(self, label, *, timeout=22):
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            for attributes in self.ui():
                if label in attributes.get("text", "") or label in attributes.get("content-desc", ""):
                    return attributes
        raise AssertionError(f"Could not find {label!r} in ExpenseFlow")

    def coordinates(self, label):
        return self.center(self.find(label))

    def center(self, node):
        x1, y1, x2, y2 = map(int, re.findall(r"\d+", node["bounds"]))
        return str((x1 + x2) // 2), str((y1 + y2) // 2)

    def tap(self, label):
        self.shell("input", "tap", *self.coordinates(label))

    def field(self, index):
        deadline = time.monotonic() + 22
        while time.monotonic() < deadline:
            fields = [node for node in self.ui() if node["class"] == "android.widget.EditText"]
            if len(fields) > index:
                return fields[index]
        raise AssertionError(f"No ExpenseFlow edit field at index {index}")

    def type(self, label, value, *, replace=False, paced=False):
        # UIAutomator omits Android's hint-text attribute from EditText XML.
        if isinstance(label, int):
            self.shell("input", "tap", *self.center(self.field(label)))
        else:
            self.tap(label)
        time.sleep(0.65)
        if replace:
            self.shell("input", "keyevent", "KEYCODE_MOVE_END")
            current_length = len(self.field(label).get("text", "")) if isinstance(label, int) else 10
            self.shell("input", "keyevent", *(["KEYCODE_DEL"] * max(10, current_length)))
        if paced and isinstance(label, int):
            self._type_paced(label, value)
        else:
            self.shell("input", "text", value.replace(" ", "%s"))
            time.sleep(0.5)
            if isinstance(label, int):
                field = self.field(label)
                assert field.get("text") == value, (label, value, field)
        self.shell("input", "keyevent", "KEYCODE_BACK")

    def _type_paced(self, index, value):
        entered = ""
        for start in range(0, len(value), 4):
            expected = value[:start + 4]
            deadline = time.monotonic() + 35
            while True:
                remaining = expected[len(entered):]
                self.shell("input", "text", remaining.replace(" ", "%s"))
                time.sleep(0.8)
                entered = self.field(index).get("text", "")
                if entered == expected:
                    break
                assert expected.startswith(entered) and time.monotonic() < deadline, (index, expected, entered)

    def screen(self, path):
        path.write_bytes(self.adb("exec-out", "screencap", "-p", binary=True))

    def inspect_db(self):
        self.shell("am", "force-stop", PACKAGE)
        database = self.adb(
            "exec-out", "run-as", PACKAGE, "cat", "databases/expenseflow.sqlite", binary=True,
        )
        connection = sqlite3.connect(":memory:")
        try:
            connection.deserialize(database)
            assert connection.execute("pragma user_version").fetchone() == (2,)
            assert connection.execute("pragma integrity_check").fetchone() == ("ok",)
            assert connection.execute("pragma foreign_key_check").fetchall() == []
            assert connection.execute("select name, currency from book").fetchall() == [
                (BOOK_NAME, "USD"),
            ]
            assert connection.execute("select name from category").fetchall() == [(CATEGORY,)]
            rows = connection.execute(
                "select id, merchant, business_date, currency, minor_units, typeof(minor_units), revision "
                "from expense"
            ).fetchall()
        finally:
            connection.close()
        assert len(rows) == 1, rows
        assert rows[0][1:] == (MERCHANT, DATE, "USD", 1234, "integer", 1), rows
        return rows[0][0]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--serial", default="emulator-5586")
    parser.add_argument("--apk", type=Path, required=True)
    parser.add_argument("--evidence", type=Path, default=Path(".qa/ef-a"))
    args = parser.parse_args()
    device = Device(args.serial)
    device.assert_airplane()
    args.evidence.mkdir(exist_ok=True, parents=True)

    result = device.adb("install", "-r", str(args.apk.resolve()))
    assert "Success" in result, result
    device.start()
    device.find("Create your expense book")
    device.type(0, BOOK_NAME)
    device.type(1, CATEGORY)
    device.tap("Create book")
    device.find("Your book is empty")
    device.screen(args.evidence / "empty.png")

    device.tap("Record expense")
    device.type(0, "12.34")
    device.type(1, DATE, replace=True)
    device.type(2, MERCHANT)
    x, y = device.coordinates("Save on this device")
    device.shell(f"input tap {x} {y}; input tap {x} {y}")
    device.find("Saved on this device")
    device.find("USD 12.34")
    device.screen(args.evidence / "saved.png")

    first_id = device.inspect_db()
    device.assert_airplane()
    device.start()
    device.find(BOOK_NAME)
    device.find(MERCHANT)
    device.find("USD 12.34")
    device.screen(args.evidence / "reopened.png")
    device.tap(MERCHANT)
    device.find("USD 12.34")
    assert device.inspect_db() == first_id
    device.assert_airplane()
    print("EF-A passed: fresh book, one USD 12.34 purchase, 1234 integer minor units, "
          "same ID after force-stop and launcher relaunch, airplane mode on and Wi-Fi off.")


if __name__ == "__main__":
    main()
