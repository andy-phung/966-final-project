import csv
from pathlib import Path
from collections import Counter

# Put this script in the same directory as the input CSV.
folder = Path(__file__).resolve().parent
input_file = folder / 'responses_cleaned.csv'
output_file = folder / 'responses_filtered.csv'

exclude = {
    '1797126481279-6098d59d4272b8',
    '1797184491507-e7bc4b9923ae6',
}

with input_file.open(newline='', encoding='utf-8-sig') as f:
    reader = csv.DictReader(f)
    fieldnames = reader.fieldnames
    rows = list(reader)

kept = [row for row in rows if row['participant_id'] not in exclude]

with output_file.open('w', newline='', encoding='utf-8') as f:
    writer = csv.DictWriter(f, fieldnames=fieldnames)
    writer.writeheader()
    writer.writerows(kept)

print(f'Removed {len(rows) - len(kept)} responses.')
print(f'Kept {len(kept)} responses from {len(set(r["participant_id"] for r in kept))} participants.')
print(f'Saved: {output_file}')

# Verify that every participant received the same questions, ignoring order.
questions = {}
for row in kept:
    pair = tuple(sorted((int(row['id_1']), int(row['id_2']))))
    questions.setdefault(row['participant_id'], Counter())[(row['tree_file'], pair)] += 1

if questions:
    reference = next(iter(questions.values()))
    identical = all(q == reference for q in questions.values())
    print(f'Identical question sets: {identical}')
    print(f'Unique questions per participant: {len(reference)}')
