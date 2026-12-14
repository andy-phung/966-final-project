import argparse
import csv
from pathlib import Path


def convert(input_path, output_path):
    if input_path.resolve() == output_path.resolve():
        raise ValueError('Input and output must be different files.')

    replacements = {'yes': '1', 'no': '0'}
    count = 0
    with input_path.open('r', encoding='utf-8-sig', newline='') as source:
        with output_path.open('w', encoding='utf-8', newline='') as destination:
            reader = csv.reader(source)
            writer = csv.writer(destination)
            for row in reader:
                count += sum(cell in replacements for cell in row)
                writer.writerow([replacements.get(cell, cell) for cell in row])
    print(f'Converted {count} cells. Saved to {output_path}')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description='Convert exact CSV cells yes/no to 1/0.')
    parser.add_argument('input', type=Path, help='Input CSV file')
    parser.add_argument('output', type=Path, nargs='?', help='Output CSV file')
    args = parser.parse_args()
    output = args.output or args.input.with_name(args.input.stem + '_numeric.csv')
    convert(args.input, output)
