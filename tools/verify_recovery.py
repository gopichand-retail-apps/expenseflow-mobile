"""Witness the recovery UI on an isolated synthetic ExpenseFlow Android installation."""

import argparse
import base64
import csv
import hashlib
import io
import json
from pathlib import Path
import re
import sqlite3
import struct
import time

from verify_ef_a import BOOK_NAME, Device, MERCHANT, PACKAGE

DOWNLOAD = '/sdcard/Download'
PNG = base64.b64decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==')


def backup_tables(raw):
    version, _, body = raw.partition(b'\n')
    if version == b'ExpenseFlow Backup 1':
        digest, _, payload = body.partition(b'\n')
        assert digest.decode() == hashlib.sha256(payload).hexdigest()
        data = json.loads(payload)
        for receipt in data['tables'].get('receipt', []):
            receipt['data'] = base64.b64decode(receipt['data'])
        return data['schema'], data['tables']

    assert version == b'ExpenseFlow Backup 2'
    assert hashlib.sha256(raw[:-32]).digest() == raw[-32:]
    stream = io.BytesIO(body[:-32])

    def frame():
        size, = struct.unpack('>I', stream.read(4))
        return json.loads(stream.read(size))

    manifest = frame()
    tables = {}
    for table in ('book', 'category', 'expense', 'receipt'):
        rows = tables[table] = []
        for _ in range(manifest['counts'][table]):
            row = frame()
            if table == 'receipt':
                row['data'] = stream.read(row['data'])
                assert hashlib.sha256(row['data']).hexdigest() == row['sha256']
            rows.append(row)
    assert not stream.read(1)
    return manifest['schema'], tables


def tap_node(device, node):
    x1, y1, x2, y2 = map(int, re.findall(r'\d+', node['bounds']))
    device.shell('input', 'tap', str((x1 + x2) // 2), str((y1 + y2) // 2))


def picker_node(nodes, label):
    for node in nodes:
        description = node.get('content-desc', '').casefold()
        if 'documentsui' in node.get('package', '') and (
            label.casefold() in (node.get('text', '').casefold(), description) or
            description.startswith(f'{label.casefold()}, ')
        ):
            return node
    return None


def picker_tap(device, label, *, downloads=False):
    last = []
    for _ in range(7):
        last = device.ui(package=None)
        if node := picker_node(last, label):
            tap_node(device, node)
            return
        if downloads:
            if node := picker_node(last, 'Downloads'):
                tap_node(device, node)
                downloads = False
            elif node := picker_node(last, 'Show roots'):
                tap_node(device, node)
        time.sleep(0.2)
    raise AssertionError(f'No {label!r}; visible labels: ' + str([
        (node.get('text'), node.get('content-desc')) for node in last
        if node.get('text') or node.get('content-desc')]))


def stop(device):
    device.shell('am', 'force-stop', device.package)


def back(device):
    device.shell('input', 'keyevent', 'KEYCODE_BACK')


def cancel_picker(device):
    for _ in range(8):
        nodes = device.ui(package=None)
        if any('documentsui' in node.get('package', '') for node in nodes):
            back(device)
            time.sleep(1)
            return
    raise AssertionError('Android picker did not open')


def snapshot(device, *, rooted_emulator=False):
    stop(device)
    database = 'databases/expenseflow.sqlite'
    if rooted_emulator:
        assert device.shell('id', '-u').strip() == '0'
        raw = device.adb('exec-out', 'cat', f'/data/user/0/{device.package}/{database}', binary=True)
    else:
        raw = device.adb('exec-out', 'run-as', device.package, 'cat', database, binary=True)
    with sqlite3.connect(':memory:') as db:
        db.deserialize(raw)
        assert db.execute('pragma integrity_check').fetchone() == ('ok',)
        assert db.execute('pragma foreign_key_check').fetchall() == []
        return {
            'book': db.execute('select * from book order by id').fetchall(),
            'category': db.execute('select * from category order by id').fetchall(),
            'expense': db.execute('select * from expense order by id').fetchall(),
            'receipt': db.execute('select id, expense_id, sha256, data from receipt order by id').fetchall(),
            'totals': db.execute('select currency, sum(minor_units) from expense group by currency').fetchall(),
        }


def choose_backup(device, filename):
    device.tap('Choose backup to restore')
    picker_tap(device, filename, downloads=True)


def verify_release_upgrade(device, apk):
    before = snapshot(device)
    assert len(before['book']) == len(before['expense']) == len(before['receipt']) == 1
    assert BOOK_NAME in before['book'][0] and before['totals'] == [('USD', 1725)]
    filenames = device.shell('ls', '-1', DOWNLOAD).splitlines()
    backup, = [name for name in filenames if name.startswith('expenseflow-') and '.efbackup' in name]
    device.start()
    device.tap('Backup and restore')
    choose_backup(device, backup)
    device.find('This device already has a book')
    assert snapshot(device) == before
    assert 'Success' in device.adb('install', '-r', str(Path(apk).resolve()))
    assert 'versionCode=2 ' in device.shell('dumpsys', 'package', PACKAGE)
    device.start()
    device.find(BOOK_NAME)
    device.tap(MERCHANT)
    device.find('USD 17.25')
    device.find('Replace receipt image')
    device.assert_airplane()
    print('Existing book survived interrupted preview and release-mode upgrade to versionCode 2.')
    device.tap('Delete expense')
    device.find('Delete this expense?')
    device.tap('Delete expense')
    device.find('Your book is empty')
    stop(device)
    device.start()
    device.find(BOOK_NAME)
    device.find('Your book is empty')
    device.assert_airplane()
    print('Confirmed expense deletion persists after restarting the offline release-mode preview.')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--serial', default='emulator-5586')
    parser.add_argument('--apk', required=True, type=Path)
    parser.add_argument('--evidence', default=Path('.qa/recovery-witness'), type=Path)
    parser.add_argument('--isolated-synthetic-install', action='store_true', required=True,
                        help='Confirm this is a disposable ExpenseFlow-only emulator installation')
    resume = parser.add_mutually_exclusive_group()
    resume.add_argument('--resume-after-correction', action='store_true',
                        help='Resume after the synthetic expense correction and canceled delete')
    resume.add_argument('--resume-at-csv-picker', action='store_true',
                        help='Resume from the Android CSV destination picker for this fixture')
    resume.add_argument('--resume-at-fresh-install', action='store_true',
                        help='Resume recovery after the disposable installation was recreated')
    arguments = parser.parse_args()
    device = Device(arguments.serial)
    device.assert_airplane()
    evidence = arguments.evidence
    evidence.mkdir(parents=True, exist_ok=True)

    if arguments.resume_at_fresh_install:
        backup, = [path.name for path in evidence.glob('expenseflow-*.efbackup')]
        raw_backup = (evidence / backup).read_bytes()
        _, tables = backup_tables(raw_backup)
        before = {
            'book': [tuple(row.values()) for row in tables['book']],
            'category': [tuple(row.values()) for row in tables['category']],
            'expense': [tuple(row.values()) for row in tables['expense']],
            'receipt': [(row['id'], row['expense_id'], row['sha256'], row['data'])
                        for row in tables['receipt']],
            'totals': [('USD', 1725)],
        }
        stop(device)
    else:
        if not arguments.resume_at_csv_picker:
            stop(device)
            device.start()
            device.find(BOOK_NAME)
            device.tap(MERCHANT)
            if not arguments.resume_after_correction:
                device.tap('Edit expense')
                device.type(0, '17.25', replace=True)
                device.tap('Save on this device')
                device.find('Save these changes?')
                device.tap('Cancel')
                device.tap('Save on this device')
                device.tap('Save correction')
                device.find('USD 17.25')
                device.tap('Delete expense')
                device.find('Delete this expense?')
                device.tap('Cancel')
            device.find('USD 17.25')
            print('Correction and canceled delete verified.')

            image = evidence / 'synthetic-receipt.png'
            image.write_bytes(PNG)
            device.adb('push', str(image.resolve()), f'{DOWNLOAD}/{image.name}')
            device.tap('Attach receipt image')
            picker_tap(device, image.name, downloads=True)
            device.find('Replace receipt image')
            print('Receipt attached through Android DocumentsUI.')
            back(device)
            device.find(MERCHANT)
            checkbox, = [node for node in device.ui() if node.get('checkable') == 'true']
            tap_node(device, checkbox)
            device.tap('Export selected (1)')
            device.tap('Choose destination')
        picker_tap(device, 'Save')
        device.find('CSV saved')
        csv_data = device.adb('exec-out', 'cat', f'{DOWNLOAD}/expenseflow-selection.csv', binary=True)
        (evidence / 'expenseflow-selection.csv').write_bytes(csv_data)
        assert [(row['merchant'], row['amount'], row['minor_units']) for row in
                csv.DictReader(io.StringIO(csv_data.decode()))] == [(MERCHANT, '17.25', '1725')]
        print('Selected CSV verified.')

        device.tap('Backup and restore')
        device.tap('Create recovery backup')
        device.find('Anyone with the file can read it')
        device.tap('Choose destination')
        picker_tap(device, 'Save')
        device.find('Backup saved')
        filenames = device.shell('ls', '-1', DOWNLOAD).splitlines()
        backup, = [name for name in filenames if name.startswith('expenseflow-') and '.efbackup' in name]
        raw_backup = device.adb('exec-out', 'cat', f'{DOWNLOAD}/{backup}', binary=True)
        (evidence / backup).write_bytes(raw_backup)
        schema, _ = backup_tables(raw_backup)
        assert schema == 2
        print('Private backup saved through Android DocumentsUI.')
        choose_backup(device, backup)
        device.find('This device already has a book')
        device.find('USD 17.25')
        device.tap('Cancel')
        before = snapshot(device)
        assert len(before['book']) == len(before['category']) == len(before['expense']) == len(before['receipt']) == 1
        assert BOOK_NAME in before['book'][0] and before['totals'] == [('USD', 1725)]
        assert before['expense'][0][8] == 3
        assert before['receipt'][0][2:] == (hashlib.sha256(PNG).hexdigest(), PNG)

        damaged = evidence / 'synthetic-damaged.efbackup'
        damaged.write_bytes(raw_backup[:-1] + bytes([raw_backup[-1] ^ 1]))
        device.adb('push', str(damaged.resolve()), f'{DOWNLOAD}/{damaged.name}')
        device.start()
        device.tap('Backup and restore')
        choose_backup(device, damaged.name)
        device.find('This backup is damaged')
        assert snapshot(device) == before

        # The exact synthetic book above was verified before uninstalling this task-owned installation.
        assert 'Success' in device.adb('uninstall', PACKAGE)
        assert 'Success' in device.adb('install', str(arguments.apk.resolve()))
    device.start()
    device.find('Create your expense book')
    device.tap('Backup and restore')
    device.tap('Choose backup to restore')
    cancel_picker(device)
    device.find('Choose backup to restore')
    choose_backup(device, backup)
    device.find('Restore preview')
    device.tap('Cancel')
    choose_backup(device, backup)
    device.find('Restore preview')
    stop(device)
    device.start()
    device.find('Create your expense book')
    device.tap('Backup and restore')
    started = time.monotonic()
    choose_backup(device, backup)
    device.find('1 expenses · 1 categories · 1 receipts')
    device.find('USD 17.25')
    device.screen(evidence / 'restore-preview.png')
    device.tap('Restore book')
    device.find(BOOK_NAME)
    elapsed = time.monotonic() - started
    assert snapshot(device) == before
    device.start()
    device.tap(MERCHANT)
    device.find('Replace receipt image')
    device.find('USD 17.25')
    device.assert_airplane()
    print(f'Recovery passed: picker, consent, selected CSV, corrupt/canceled/conflicting restore, '
          f'process interruption before commit, fresh install, exact persisted book and receipt. '
          f'UI chooser-to-ledger witness: {elapsed:.1f}s including automation waits. Backup SHA-256: '
          f'{hashlib.sha256(raw_backup).hexdigest()}.')


if __name__ == '__main__':
    main()
