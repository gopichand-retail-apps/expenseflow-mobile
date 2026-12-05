"""Drive ExpenseFlow and Android DocumentsUI on a disposable, offline ExpenseFlow emulator."""

import argparse
import csv
import hashlib
import json
from pathlib import Path
import struct
import time
import zlib

from verify_ef_a import BOOK_NAME, CATEGORY, PACKAGE, Device
from verify_recovery import DOWNLOAD, back, backup_tables, cancel_picker, choose_backup, picker_tap, snapshot, stop


def synthetic_png(sample, *, height=1194):
    def chunk(tag, data):
        return struct.pack('>I', len(data)) + tag + data + struct.pack('>I', zlib.crc32(tag + data))

    width = 1536
    pixels = bytearray((width * 4 + 1) * height)
    pixels[1:5] = bytes([sample, 10, 20, 255])
    return (b'\x89PNG\r\n\x1a\n'
            + chunk(b'IHDR', struct.pack('>IIBBBBB', width, height, 8, 6, 0, 0, 0))
            + chunk(b'IDAT', zlib.compress(pixels, level=0))
            + chunk(b'IEND', b''))


def attach_book(device, evidence, start):
    device.start()
    if start == 1:
        device.find('Create your expense book')
        device.type(0, BOOK_NAME)
        device.type(1, CATEGORY)
        device.tap('Create book')
    for sample in range(start, 6):
        filename = f'expenseflow-v6-receipt-{sample}.png'
        image = evidence / filename
        png = synthetic_png(sample)
        image.write_bytes(png)
        device.adb('push', str(image.resolve()), f'{DOWNLOAD}/{filename}')
        name = f'Synthetic purchase {sample}'
        device.tap('Record expense')
        device.type(0, f'{sample}.25')
        if sample == 5:
            device.tap('Currency')
            device.tap('EUR')
        device.type(1, f'2026-11-0{sample}', replace=True)
        device.type(2, name)
        device.tap('Save on this device')
        device.tap('Attach receipt image')
        picker_tap(device, filename, downloads=True)
        device.find('Replace receipt image')
        back(device)
        print(f'Attached {filename} through DocumentsUI, {len(png)} bytes.')


def export_backup(device, evidence):
    previous = set(device.shell('ls', '-1', DOWNLOAD).splitlines())
    device.start()
    device.tap('Backup and restore')
    device.tap('Create recovery backup')
    device.find('Anyone with the file can read it')
    device.tap('Choose destination')
    picker_tap(device, 'Save')
    device.find('Backup saved')
    files = set(device.shell('ls', '-1', DOWNLOAD).splitlines()) - previous
    filename, = [name for name in files if name.startswith('expenseflow-') and name.endswith('.efbackup')]
    device.adb('pull', f'{DOWNLOAD}/{filename}', str(evidence / filename))
    return filename


def restore_backup(device, evidence, filename, apk, before):
    device.start()
    device.tap('Backup and restore')
    choose_backup(device, filename)
    device.find('This device already has a book')
    assert snapshot(device) == before

    assert 'Success' in device.adb('uninstall', PACKAGE)
    assert 'Success' in device.adb('install', str(apk.resolve()))
    device.start()
    device.find('Create your expense book')
    device.tap('Backup and restore')
    device.tap('Choose backup to restore')
    cancel_picker(device)
    device.find('Transfer canceled.')
    choose_backup(device, filename)
    device.find('Restore preview')
    device.tap('Cancel')
    choose_backup(device, filename)
    device.find('Restore preview')
    stop(device)
    device.start()
    device.find('Create your expense book')
    directory = 'databases/expenseflow-transfer'
    assert not device.shell('run-as', PACKAGE, 'ls', '-A', directory).strip()
    device.tap('Backup and restore')
    started = time.monotonic()
    choose_backup(device, filename)
    device.find('5 expenses · 1 categories · 5 receipts', timeout=60)
    device.find('USD 11.00')
    device.find('EUR 5.25')
    device.screen(evidence / 'restore-preview.png')
    device.tap('Restore book')
    device.find(BOOK_NAME, timeout=60)
    elapsed = time.monotonic() - started
    assert snapshot(device) == before
    device.start()
    device.tap('Synthetic purchase 5')
    device.find('Replace receipt image')
    device.assert_airplane()
    print(f'Fresh UI restore reconciled all SQLite rows and receipt bytes after restart in {elapsed:.1f}s.')


def verify_period_picker(device, evidence, before):
    back(device)
    device.tap('Monthly review')
    device.type(0, '2026-11', replace=True)
    device.type(1, 'Synthetic purchase')
    device.tap('Apply filters')
    device.tap('View all USD expenses')
    device.tap('Export filtered month and currency')
    device.find('4 expenses.')
    device.find('Receipt images are excluded.')
    device.tap('Choose destination')
    cancel_picker(device)
    assert 'expenseflow-2026-11-USD.csv' not in device.shell('ls', '-1', DOWNLOAD)
    device.tap('Export filtered month and currency')
    device.tap('Choose destination')
    picker_tap(device, 'Save')
    device.find('CSV saved')
    filename = 'expenseflow-2026-11-USD.csv'
    path = evidence / filename
    device.adb('pull', f'{DOWNLOAD}/{filename}', str(path))
    with path.open(encoding='utf-8', newline='') as csv_file:
        reader = csv.DictReader(csv_file)
        assert reader.fieldnames == [
            'id', 'business_date', 'merchant', 'category', 'currency', 'amount', 'minor_units', 'note',
        ]
        rows = list(reader)
    assert {row['id'] for row in rows} == {row[0] for row in before['expense'] if row[4] == 'USD'}
    assert {row['currency'] for row in rows} == {'USD'}
    assert sum(int(row['minor_units']) for row in rows) == 1100
    print('Filtered USD CSV canceled, then saved through DocumentsUI with four exact IDs and 1,100 minor units.')


def seed_many_expenses(path):
    count = 50017
    digest = hashlib.sha256()
    with path.open('wb') as archive:
        def write(data):
            archive.write(data)
            digest.update(data)

        def frame(value):
            data = json.dumps(value, separators=(',', ':')).encode()
            write(struct.pack('>I', len(data)))
            write(data)

        write(b'ExpenseFlow Backup 2\n')
        frame({'schema': 2, 'currencyExponents': {'USD': 2, 'EUR': 2, 'JPY': 0},
               'counts': {'book': 1, 'category': 1, 'expense': count, 'receipt': 0}})
        frame({'id': 'synthetic-volume-book', 'singleton': 1, 'name': 'Synthetic volume book',
               'currency': 'USD', 'locale': 'en-US'})
        frame({'id': 'synthetic-volume-category', 'book_id': 'synthetic-volume-book',
               'name': 'Supplies', 'normalized_name': 'supplies', 'archived': 0})
        at = '2026-11-01T00:00:00.000Z'
        for number in range(1, count + 1):
            frame({'id': f'synthetic-{number:05d}', 'book_id': 'synthetic-volume-book',
                   'category_id': 'synthetic-volume-category', 'business_date': '2026-11-01',
                   'currency': 'USD', 'minor_units': number, 'merchant': 'Synthetic merchant',
                   'note': None, 'revision': 1, 'created_at': at, 'updated_at': at})
        archive.write(digest.digest())


def package_installed(device):
    return f'package:{PACKAGE}' in device.shell('pm', 'list', 'packages', PACKAGE).splitlines()


def restore_volume(device, filename, apk):
    if package_installed(device):
        assert 'Success' in device.adb('uninstall', PACKAGE)
    assert 'Success' in device.adb('install', str(apk.resolve()))
    device.start()
    device.find('Create your expense book')
    device.tap('Backup and restore')
    started = time.monotonic()
    choose_backup(device, filename)
    device.find('50017 expenses · 1 categories · 0 receipts', timeout=90)
    device.find('USD 12508751.53')
    device.tap('Restore book')
    device.find('Synthetic volume book', timeout=90)
    return time.monotonic() - started, snapshot(device)


def verify_many_expenses(device, evidence, apk):
    # Only replace the disposable installation created by the receipt witness.
    if package_installed(device):
        existing = snapshot(device)
        names = {row[2] for row in existing['book']}
        assert not names or (names == {BOOK_NAME} and len(existing['receipt']) == 5) or (
            names == {'Synthetic volume book'}
            and len(existing['expense']) == 50017
            and existing['totals'] == [('USD', 1250875153)]
        )
    seed = evidence / 'v6-many-rows-seed.efbackup'
    seed_many_expenses(seed)
    device.adb('push', str(seed.resolve()), f'{DOWNLOAD}/{seed.name}')
    _, source = restore_volume(device, seed.name, apk)
    assert len(source['expense']) == 50017 and source['totals'] == [('USD', 1250875153)]
    filename = export_backup(device, evidence)
    exported = evidence / filename
    assert exported.read_bytes() == seed.read_bytes()
    elapsed, restored = restore_volume(device, filename, apk)
    assert restored == source
    device.start()
    device.find('Synthetic volume book')
    device.assert_airplane()
    print(f'50017 expenses round-tripped through DocumentsUI, {exported.stat().st_size} bytes, '
          f'{elapsed:.1f}s chooser-to-ledger, SHA-256 {hashlib.sha256(exported.read_bytes()).hexdigest()}.')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--serial', required=True)
    parser.add_argument('--apk', required=True, type=Path)
    parser.add_argument('--evidence', required=True, type=Path)
    parser.add_argument('--isolated-synthetic-install', action='store_true', required=True)
    parser.add_argument('--start-receipt', type=int, choices=range(1, 7), default=1,
                        help='Next purchase to create. Use 6 when all five purchases are attached.')
    parser.add_argument('--many-rows', action='store_true',
                        help='After the receipt witness passes, re-use only its disposable installation.')
    args = parser.parse_args()
    device = Device(args.serial)
    device.assert_airplane()
    args.evidence.mkdir(parents=True, exist_ok=True)

    if args.many_rows:
        verify_many_expenses(device, args.evidence, args.apk)
        return

    assert 'Success' in device.adb('install', '-r', str(args.apk.resolve()))
    attach_book(device, args.evidence, args.start_receipt)
    hashes = {f'Synthetic purchase {sample}': hashlib.sha256(synthetic_png(sample)).hexdigest()
              for sample in range(1, 6)}
    before = snapshot(device)
    assert len(before['receipt']) == 5
    names = {row[0]: row[6] for row in before['expense']}
    assert {names[row[1]]: row[2] for row in before['receipt']} == hashes
    assert before['totals'] == [('EUR', 525), ('USD', 1100)]
    filename = export_backup(device, args.evidence)
    raw = (args.evidence / filename).read_bytes()
    schema, tables = backup_tables(raw)
    assert schema == 2 and raw.startswith(b'ExpenseFlow Backup 2\n')
    assert len(raw) > 32 * 1024 * 1024
    assert len(tables['receipt']) == 5
    print(f'Exported {len(raw)} bytes. SHA-256 {hashlib.sha256(raw).hexdigest()}.')
    restore_backup(device, args.evidence, filename, args.apk, before)
    verify_period_picker(device, args.evidence, before)


if __name__ == '__main__':
    main()
