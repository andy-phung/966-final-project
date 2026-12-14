"""Rank grouping errors and processing effort (Python 3.10+, standard library).

Place next to the four evaluation CSVs and run:
    python rank_evaluation.py --n1 10 --n2 5 --n3 5
N1 = questions; N2 = UI errors; N3 = UI processing effort (per source).
"""
import argparse
import csv
import math
import re
from collections import defaultdict
from pathlib import Path
from statistics import mean

# Filenames and headers match the evaluation CSVs.
FILES = {
    'truth': 'ground_truth.csv',
    'model': 'inference_judgements.csv',
    'human': 'participant_responses_filtered.csv',
    'average': 'participant_responses_filtered_and_averaged.csv',
}
ITERATION_HEADERS = ('iterations', 'mcmc_iterations', 'iteration_count',
                     'num_iterations', 'n_iterations', 'inference_iterations')
KEY_COLUMNS = ('tree_file', 'id_1', 'id_2')


def read_csv(path, required):
    with path.open(encoding='utf-8-sig', newline='') as f:
        reader = csv.DictReader(f)
        headers = reader.fieldnames or []
        missing = set(required) - set(headers)
        if missing:
            raise ValueError(f'{path.name}: missing columns {sorted(missing)}')
        rows = list(reader)
    if not rows:
        raise ValueError(f'{path.name} is empty')
    return rows, headers


def ui_name(value):
    name = value.strip().replace('\\', '/').rsplit('/', 1)[-1]
    if not name:
        raise ValueError('Empty UI filename')
    return name


def question(row):
    a, b = sorted((int(row['id_1']), int(row['id_2'])))
    if a == b:
        raise ValueError(f'Identical rectangle IDs: {row}')
    return ui_name(row['tree_file']), a, b


def number(value, low=0, high=math.inf):
    x = float(value)
    if not math.isfinite(x) or not low <= x <= high:
        raise ValueError(f'Invalid numeric value {value!r}')
    return x


def answer(value):
    # Also accepts exact yes/no, in case the Julia output was not converted yet.
    value = {'yes': '1', 'no': '0'}.get(value, value)
    x = number(value, 0, 1)
    if x not in (0, 1):
        raise ValueError(f'Expected 0 or 1, got {value!r}')
    return int(x)


def insert_unique(mapping, key, value):
    if key in mapping:
        raise ValueError(f'Duplicate key: {key}')
    mapping[key] = value


def same_keys(a, b, label):
    missing, extra = set(a) - set(b), set(b) - set(a)
    if missing or extra:
        raise ValueError(f'{label}: {len(missing)} missing, {len(extra)} extra. '
                         f'Examples: missing={sorted(missing)[:3]}, extra={sorted(extra)[:3]}')


def natural_key(s):
    return tuple(int(p) if p.isdigit() else p.lower() for p in re.split(r'(\d+)', s))


def ui_sort(row):
    return (natural_key(row['tree_file']), row.get('id_1', 0), row.get('id_2', 0))


def group_by_ui(questions):
    groups = defaultdict(list)
    for q in questions:
        groups[q[0]].append(q)
    return groups


def question_row(q, truth):
    return dict(tree_file=q[0], id_1=q[1], id_2=q[2], ground_truth=truth[q])


def rank_rows(rows, metric, limit, include_ties):
    # Stable secondary ordering makes ties reproducible, not meaningful differences.
    ordered = sorted(rows, key=lambda r: (-r[metric], ui_sort(r)))
    selected = ordered[:limit]
    if selected and include_ties:
        selected = [r for r in ordered if r[metric] >= selected[-1][metric]]
    ranked = []
    previous = None
    rank = 0
    for i, row in enumerate(selected, 1):
        if previous is None or row[metric] != previous:
            rank = i
        ranked.append(dict(rank=rank, **row))
        previous = row[metric]
    omitted_ties = (sum(r[metric] == selected[-1][metric] for r in ordered[len(selected):])
                    if selected else 0)
    return ranked, omitted_ties


def write_csv(path, rows):
    with path.open('w', encoding='utf-8', newline='') as f:
        writer = csv.DictWriter(f, fieldnames=list(rows[0]))
        writer.writeheader()
        writer.writerows(rows)


def evaluate(args):
    folder = args.input_dir
    paths = {k: folder / name for k, name in FILES.items()}
    if args.model_file is not None:
        paths['model'] = args.model_file
    elif not paths['model'].exists():
        # The Julia generator's default filename uses US spelling.
        paths['model'] = folder / 'inference_judgments.csv'

    truth, model = {}, {}
    rows, _ = read_csv(paths['truth'], (*KEY_COLUMNS, 'answer'))
    for row in rows:
        insert_unique(truth, question(row), answer(row['answer']))
    rows, headers = read_csv(paths['model'], (*KEY_COLUMNS, 'answer'))
    iteration_column = next((c for c in ITERATION_HEADERS if c in headers), None)
    iteration_sets = defaultdict(set)
    for row in rows:
        q = question(row)
        insert_unique(model, q, answer(row['answer']))
        if iteration_column:
            count = number(row[iteration_column], 1)
            if not count.is_integer():
                raise ValueError(f'{q[0]}: noninteger iteration count {count}')
            iteration_sets[q[0]].add(int(count))
    same_keys(truth, model, 'Ground truth vs model')
    if any(len(values) != 1 for values in iteration_sets.values()):
        raise ValueError('Expected one consistent MCMC iteration count per UI.')
    iterations = {ui: next(iter(values)) for ui, values in iteration_sets.items()}

    human = defaultdict(dict)
    participant_questions = defaultdict(set)
    rows, _ = read_csv(paths['human'], (*KEY_COLUMNS, 'participant_id', 'answer', 'response_ms'))
    for row in rows:
        q, pid = question(row), row['participant_id'].strip()
        if not pid:
            raise ValueError('Empty participant ID')
        insert_unique(human[q], pid, (answer(row['answer']), number(row['response_ms'])))
        participant_questions[pid].add(q)
    for pid, qs in participant_questions.items():
        same_keys(human, qs, f'Participant {pid}')
    if set(human) - set(truth):
        raise ValueError(f'Human questions missing from ground truth: {sorted(set(human)-set(truth))[:5]}')

    averaged = {}
    rows, _ = read_csv(paths['average'], (*KEY_COLUMNS, 'mean_answer', 'mean_response_ms'))
    for row in rows:
        q = question(row)
        insert_unique(averaged, q, (number(row['mean_answer'], 0, 1), number(row['mean_response_ms'])))
        if 'n_participants' in row and int(row['n_participants']) != len(human.get(q, {})):
            raise ValueError(f'{q}: inconsistent participant count')
    same_keys(human, averaged, 'Raw vs averaged participant data')
    for q, responses in human.items():
        a, rt = averaged[q]
        if not math.isclose(a, mean(x[0] for x in responses.values()), abs_tol=0.0005):
            raise ValueError(f'{q}: averaged answer disagrees with raw answers')
        if not math.isclose(rt, mean(x[1] for x in responses.values()), abs_tol=0.5):
            raise ValueError(f'{q}: averaged response time disagrees with raw times')

    # Human error is the fraction of individual answers that are wrong, NOT
    # the error of a rounded majority response. Use raw counts for exact rates.
    human_questions = []
    for q, responses in human.items():
        errors = sum(a != truth[q] for a, _ in responses.values())
        n = len(responses)
        human_questions.append(dict(**question_row(q, truth),
            mean_human_answer=averaged[q][0], n_participants=n, n_errors=errors,
            error_rate=errors/n, accuracy=(n-errors)/n,
            mean_response_ms=averaged[q][1]))

    model_keys = human.keys() if args.model_scope == 'human' else model.keys()
    model_questions = [dict(**question_row(q, truth), model_answer=model[q],
                            error_rate=int(model[q] != truth[q]),
                            accuracy=int(model[q] == truth[q])) for q in model_keys]

    human_uis, human_times = [], []
    for ui, qs in group_by_ui(human).items():
        responses = [(q, a) for q in qs for a, _ in human[q].values()]
        errors = sum(a != truth[q] for q, a in responses)
        n = len(responses)
        human_uis.append(dict(tree_file=ui, n_questions=len(qs), n_responses=n,
                              n_errors=errors, error_rate=errors/n, accuracy=(n-errors)/n))
        human_times.append(dict(tree_file=ui, n_questions=len(qs), n_responses=n,
                                mean_response_ms=mean(averaged[q][1] for q in qs)))

    model_uis, model_times = [], []
    for ui, qs in group_by_ui(model_keys).items():
        errors = sum(model[q] != truth[q] for q in qs)
        n = len(qs)
        model_uis.append(dict(tree_file=ui, n_questions=n, n_errors=errors,
                              error_rate=errors/n, accuracy=(n-errors)/n))
        if ui in iterations:
            model_times.append(dict(tree_file=ui, mcmc_iterations=iterations[ui]))

    specs = [
        ('human_question_errors', 'Human: questions with highest error rates', human_questions, 'error_rate', args.n1),
        ('model_question_errors', 'Model: questions with highest error rates', model_questions, 'error_rate', args.n1),
        ('human_ui_errors', 'Human: UIs with highest error rates', human_uis, 'error_rate', args.n2),
        ('model_ui_errors', 'Model: UIs with highest error rates', model_uis, 'error_rate', args.n2),
        ('human_slowest_uis', 'Human: UIs with longest mean response times', human_times, 'mean_response_ms', args.n3),
        ('model_slowest_uis', 'Model: UIs with most MCMC iterations', model_times, 'mcmc_iterations', args.n3),
    ]
    out = args.output_dir or folder / 'ranking_results'
    out.mkdir(parents=True, exist_ok=True)
    report = [f'Human scope: {len(human_uis)} UIs, {len(human_questions)} questions, {len(participant_questions)} participants',
              f'Model scope: {args.model_scope} ({len(model_uis)} UIs, {len(model_questions)} questions)',
              'CSV error_rate and accuracy are fractions (0–1). Ties share a rank.',
              'Model timing is MCMC iteration count, not wall-clock duration.']
    for filename, title, data, metric, limit in specs:
        report.append('\n' + title)
        path = out / (filename + '.csv')
        if not data:
            report.append('Unavailable: no MCMC iteration column in the model CSV.')
            # Prevent an obsolete ranking from a previous run being mistaken for new data.
            if path.exists():
                path.unlink()
            continue
        ranked, omitted = rank_rows(data, metric, limit, args.include_ties)
        write_csv(path, ranked)
        report.append(f'Showing {len(ranked)} of {len(data)} entries:')
        for r in ranked:
            label = r['tree_file']
            if 'id_1' in r:
                label += f" (IDs {r['id_1']}, {r['id_2']})"
            x = r[metric]
            value = (f'{x:.2%} error' if metric == 'error_rate' else
                     f'{x:.1f} ms' if metric == 'mean_response_ms' else f'{x} iterations')
            report.append(f"  {r['rank']:>2}. {label}: {value}")
        if omitted:
            report.append(f'  {omitted} additional entries tied at the cutoff; use --include-ties to show them.')
        if metric == 'mcmc_iterations' and len({r[metric] for r in data}) == 1:
            report.append('  All model iteration counts are identical; no meaningful timing ranking.')
        if filename == 'model_question_errors':
            report.append('  One prediction per question: errors are either 0% or 100%.')
    text = '\n'.join(report) + '\n'
    (out / 'summary.txt').write_text(text, encoding='utf-8')
    print(text)
    print(f'Results saved to {out}')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--n1', type=int, default=10, help='Top questions per source (default 10)')
    parser.add_argument('--n2', type=int, default=5, help='Top UIs by error per source (default 5)')
    parser.add_argument('--n3', type=int, default=5, help='Top UIs by processing effort per source (default 5)')
    parser.add_argument('--input-dir', type=Path, default=Path(__file__).resolve().parent)
    parser.add_argument('--output-dir', type=Path)
    parser.add_argument('--model-file', type=Path, help='Override model CSV path')
    parser.add_argument('--model-scope', choices=('all', 'human'), default='all',
                        help='Rank model across all UIs, or only the human-tested questions/UIs')
    parser.add_argument('--include-ties', action='store_true', help='Include all entries tied at each cutoff')
    args = parser.parse_args()
    if min(args.n1, args.n2, args.n3) < 1:
        parser.error('N1, N2 and N3 must be positive integers')
    evaluate(args)
