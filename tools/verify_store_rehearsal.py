"""Exercise two release APKs on a rooted, offline ExpenseFlow QA emulator."""

import argparse
import csv
import hashlib
from pathlib import Path
import time

from verify_ef_a import AVD, Device
from verify_large_recovery import export_backup, synthetic_png
from verify_recovery import DOWNLOAD, back, cancel_picker, choose_backup, picker_tap, snapshot, stop


REHEARSAL = 'com.gopichandretailapps.expenseflow.rehearsal'
AVD_16K = 'ExpenseFlow_V7_API36_16K'
MIB = 1024 * 1024
BOOK_NAME = 'QA book'
CATEGORY = 'Stock'
MERCHANTS = ['Desk A', 'Desk B', 'Travel', 'Desk D']
CSV = 'expenseflow-2026-11-USD.csv'


def assert_staging_empty(device):
    staging = f'/data/user/0/{device.package}/databases/expenseflow-transfer'
    assert not device.shell('ls', '-A', staging).strip()


def book(device):
    return snapshot(device, rooted_emulator=True)


def install(device, apk, *, upgrade=False):
    options = ['-r'] if upgrade else []
    assert 'Success' in device.adb('install', '--no-streaming', *options, str(apk.resolve()), timeout=180)
    device.start()


def make_book(device, evidence):
    device.find('Create your expense book', timeout=65)
    device.type(0, BOOK_NAME, paced=True)
    device.type(1, CATEGORY, paced=True)
    device.tap('Create book')
    for index, merchant in enumerate(MERCHANTS, 1):
        photo = evidence / f'expenseflow-v7-receipt-{index}.png'
        photo.write_bytes(synthetic_png(index, height=1195))
        assert 7 * MIB <= photo.stat().st_size < 8 * MIB
        device.adb('push', str(photo.resolve()), f'{DOWNLOAD}/{photo.name}')
        device.tap('Record expense')
        device.type(0, f'{index}.25', paced=True)
        if index == 4:
            device.tap('Currency')
            device.tap('EUR')
        device.type(1, f'2026-11-0{index}', replace=True, paced=True)
        device.type(2, merchant, paced=True)
        device.tap('Save on this device')
        device.tap('Attach receipt image')
        picker_tap(device, photo.name, downloads=True)
        device.find('Replace receipt image')
        back(device)
        print(f'Attached {photo.name} ({photo.stat().st_size} bytes).')
    before = book(device)
    assert before['totals'] == [('EUR', 425), ('USD', 675)]
    assert len(before['expense']) == len(before['receipt']) == 4
    merchants = {row[0]: row[6] for row in before['expense']}
    assert {merchants[expense]: digest for _, expense, digest, _ in before['receipt']} == {
        name: hashlib.sha256(synthetic_png(index, height=1195)).hexdigest()
        for index, name in enumerate(MERCHANTS, 1)
    }
    assert {row[8] for row in before['expense']} == {2}  # Receipt changes advance the revision.
    return before


def export_filtered(device, evidence, before):
    device.start()
    device.tap('Monthly review')
    device.type(0, '2026-11', replace=True, paced=True)
    device.type(1, 'Desk', paced=True)
    device.tap('Apply filters')
    device.tap('View all USD expenses')
    device.tap('Export filtered month and currency')
    device.find('2 expenses.')
    device.tap('Choose destination')
    picker_tap(device, 'Save')
    device.find('CSV saved')
    csv_path = evidence / CSV
    device.adb('pull', f'{DOWNLOAD}/{CSV}', str(csv_path.resolve()))
    with csv_path.open(encoding='utf-8', newline='') as handle:
        rows = list(csv.DictReader(handle))
    assert {row['id'] for row in rows} == {row[0] for row in before['expense'] if row[6] in MERCHANTS[:2]}
    assert {row['currency'] for row in rows} == {'USD'}
    assert sum(int(row['minor_units']) for row in rows) == 350
    assert book(device) == before
    print('November Desk USD export contains two exact IDs and 350 minor units.')


def activity_creations(device):
    return device.adb('logcat', '-d', '-b', 'events', '-s', 'wm_on_create_called').count(
        'com.gopichandretailapps.expenseflow.MainActivity,')


def open_restore_picker(device):
    restore_page(device)
    device.tap('Choose backup to restore')
    deadline = time.monotonic() + 25
    while time.monotonic() < deadline:
        if any('documentsui' in row.get('package', '') for row in device.ui(package=None)):
            return
    raise AssertionError('DocumentsUI did not open')


def interrupted_picker(device, filename, before):
    open_restore_picker(device)

    # Android recreates activities that do not handle the bold-text configuration change.
    original = device.shell('settings', 'get', 'secure', 'font_weight_adjustment').strip()
    count = activity_creations(device)
    try:
        device.shell('settings', 'put', 'secure', 'font_weight_adjustment', '300' if original != '300' else '0')
        picker_tap(device, filename, downloads=True)
        device.find('File transfer interrupted', timeout=40)
        assert activity_creations(device) > count
        device.tap('OK')
        device.find(BOOK_NAME)
    finally:
        if original == 'null':
            device.shell('settings', 'delete', 'secure', 'font_weight_adjustment')
        else:
            device.shell('settings', 'put', 'secure', 'font_weight_adjustment', original)
    assert_staging_empty(device)
    assert book(device) == before
    print('Activity recreated behind DocumentsUI. Late selection was discarded, restart guidance was shown, and source was intact.')


def restore_page(device):
    device.start()
    device.tap('Backup and restore')


def free_kib(device):
    return int(device.shell('df', '-k', '/data').splitlines()[-1].split()[3])


def low_storage(device, filename, before):
    # Open the picker before filling /data so we exercise an actual file selection.
    open_restore_picker(device)
    filler = device.shell('mktemp', '/data/local/tmp/expenseflow-v7-fill-XXXXXX').strip()
    assert filler.startswith('/data/local/tmp/expenseflow-v7-fill-')
    try:
        free = free_kib(device)
        assert 128 * 1024 < free < 8 * 1024 * 1024, free
        # The ~28 MiB archive exceeds available space before SQLite staging.
        device.adb('shell', 'fallocate', '-l', str((free - 25 * 1024) * 1024), filler, timeout=150)
        constrained = free_kib(device)
        assert 21 * 1024 <= constrained <= 29 * 1024, constrained
        print(f'Usable space before selecting the backup: {constrained} KiB.')
        picker_tap(device, filename, downloads=True)
        deadline = time.monotonic() + 45
        while time.monotonic() < deadline:
            nodes = device.ui(package=None)
            labels = [
                (row.get('content-desc', '') + row.get('text', '')).casefold()
                for row in nodes if row.get('package') == device.package
            ]
            if any('available storage' in label for label in labels):
                outcome = 'ExpenseFlow reported insufficient storage.'
                break
            # DocumentsUI may refuse the selection and return RESULT_CANCELED.
            if 'transfer canceled.' in labels:
                outcome = 'DocumentsUI returned cancellation under storage pressure.'
                break
        else:
            raise AssertionError('Missing storage error. Visible labels: ' + str([
                (row.get('text'), row.get('content-desc')) for row in nodes
                if row.get('text') or row.get('content-desc')]))
        assert_staging_empty(device)
        assert book(device) == before
        print(outcome)
        print('Staging was cleaned and the target matched its prior state.')
    finally:
        device.shell('rm', '-f', filler)


def restore_fresh(device, filename, before):
    restore_page(device)
    device.tap('Choose backup to restore')
    cancel_picker(device)
    device.find('Transfer canceled.')
    assert_staging_empty(device)
    empty = book(device)
    assert all(not rows for rows in empty.values())
    print('Cancel cleaned the picker staging and left the fresh target empty.')

    restore_page(device)
    choose_backup(device, filename)
    device.find('Restore preview', timeout=50)
    stop(device)
    device.start()
    device.find('Create your expense book')
    assert_staging_empty(device)
    assert book(device) == empty
    print('Force-stop at the restore preview left an empty target. Relaunch swept private staging.')

    low_storage(device, filename, empty)
    confirm_restore(device, filename, before)


def confirm_restore(device, filename, before):
    restore_page(device)
    started = time.monotonic()
    choose_backup(device, filename)
    device.find('4 expenses · 1 categories · 4 receipts', timeout=50)
    device.find('USD 6.75')
    device.find('EUR 4.25')
    device.tap('Restore book')
    device.find(BOOK_NAME, timeout=50)
    assert_staging_empty(device)
    assert book(device) == before
    device.start()
    device.tap(MERCHANTS[-1])
    device.find('Replace receipt image')
    print(f'Fresh restore reconciled all rows, revisions and image bytes after restart ({time.monotonic() - started:.1f}s).')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--serial', required=True)
    parser.add_argument('--avd', choices=[AVD, AVD_16K], required=True)
    parser.add_argument('--previous', required=True, type=Path)
    parser.add_argument('--candidate', required=True, type=Path)
    parser.add_argument('--evidence', required=True, type=Path)
    parser.add_argument('--isolated-synthetic-install', action='store_true', required=True)
    parser.add_argument('--resume-empty-install', action='store_true',
                        help='Reuse the already installed, verified-empty rehearsal version 4.')
    args = parser.parse_args()
    device = Device(args.serial, package=REHEARSAL, avd=args.avd)
    assert device.shell('id', '-u').strip() == '0'
    device.assert_airplane()
    installed = f'package:{REHEARSAL}' in device.shell('pm', 'list', 'packages', REHEARSAL).splitlines()
    assert installed == args.resume_empty_install
    assert CSV not in device.shell('ls', '-1', DOWNLOAD).splitlines()
    print('Kernel page size:', device.shell('getconf', 'PAGE_SIZE').strip())
    args.evidence.mkdir(parents=True, exist_ok=True)

    if args.resume_empty_install:
        assert all(not rows for rows in book(device).values())
        device.start()
    else:
        install(device, args.previous)
    package = device.shell('dumpsys', 'package', REHEARSAL)
    assert 'versionCode=4 ' in package and 'android.permission.INTERNET' not in package
    before = make_book(device, args.evidence)
    export_filtered(device, args.evidence, before)
    filename = export_backup(device, args.evidence)
    archive = args.evidence / filename
    print(f'Recovery file {archive.stat().st_size} bytes, SHA-256 {hashlib.sha256(archive.read_bytes()).hexdigest()}.')

    install(device, args.candidate, upgrade=True)
    package = device.shell('dumpsys', 'package', REHEARSAL)
    assert 'versionCode=5 ' in package and 'android.permission.INTERNET' not in package
    device.find(BOOK_NAME)
    assert book(device) == before
    print('Same-package, same-key release upgrade from 4 to 5 preserved every committed row and receipt.')
    interrupted_picker(device, filename, before)

    assert 'Success' in device.adb('uninstall', REHEARSAL)
    install(device, args.candidate)
    restore_fresh(device, filename, before)
    device.assert_airplane()


if __name__ == '__main__':
    main()
