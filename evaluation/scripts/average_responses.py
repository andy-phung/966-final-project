"""Average participant answers and response times for each UI and unordered pair."""
import argparse
import csv
import math
from collections import defaultdict
from pathlib import Path
from statistics import mean


def average_responses(input_path, output_path):
    groups = defaultdict(dict)
    participant_questions = defaultdict(set)
    with open(input_path, newline='', encoding='utf-8-sig') as f:
        for row in csv.DictReader(f):
            participant = row['participant_id']
            id_1, id_2 = sorted((int(row['id_1']), int(row['id_2'])))
            key = (row['tree_file'], id_1, id_2)
            answer = row['answer'].strip().lower()
            if answer not in ('yes', 'no'):
                raise ValueError(f'Invalid answer: {answer!r}')
            response_ms = float(row['response_ms'])
            if not math.isfinite(response_ms) or response_ms < 0:
                raise ValueError(f'Invalid response time: {response_ms}')
            if participant in groups[key]:
                raise ValueError(f'Duplicate question for {participant}: {key}')
            groups[key][participant] = (int(answer == 'yes'), response_ms)
            participant_questions[participant].add(key)

    if not groups:
        raise ValueError('No responses found.')
    expected = set(groups)
    for participant, questions in participant_questions.items():
        if questions != expected:
            raise ValueError(f'Participant {participant} has a different question set.')

    fields = ['tree_file', 'id_1', 'id_2', 'mean_answer', 'mean_response_ms', 'n_participants']
    with open(output_path, 'w', newline='', encoding='utf-8') as f:
        writer = csv.DictWriter(f, fieldnames=fields)
        writer.writeheader()
        for (tree_file, id_1, id_2), responses in sorted(groups.items()):
            writer.writerow({
                'tree_file': tree_file,
                'id_1': id_1,
                'id_2': id_2,
                'mean_answer': mean(a for a, _ in responses.values()),
                'mean_response_ms': mean(rt for _, rt in responses.values()),
                'n_participants': len(responses),
            })
    print(f'Wrote {len(groups)} questions across {len({k[0] for k in groups})} UIs, '
          f'averaged over {len(participant_questions)} participants, to {output_path}')


if __name__ == '__main__':
    folder = Path(__file__).resolve().parent
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('input', nargs='?', type=Path, default=folder / 'responses_filtered.csv')
    parser.add_argument('output', nargs='?', type=Path, default=folder / 'responses_averaged.csv')
    args = parser.parse_args()
    if args.input.resolve() == args.output.resolve():
        parser.error('Input and output must be different files.')
    average_responses(args.input, args.output)
