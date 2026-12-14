"""Evaluate UI grouping judgments. Python 3.10+; no external packages.

Put the four input CSVs next to this script, then run:
    python evaluate_results.py

Questions are matched by (tree_file, sorted(id_1, id_2)), never pair_index.
If a header is not recognized, edit COLUMN_OVERRIDES below.
"""
import argparse
import csv
import math
import re
from collections import defaultdict
from pathlib import Path
from statistics import mean, correlation

FILES = {
    'truth': 'ground_truth.csv',
    'model': 'inference_judgements.csv',
    'human': 'participant_responses_filtered.csv',
    'average': 'participant_responses_filtered_and_averaged.csv',
}

# Optional exact header overrides, e.g. {'model': {'answer': 'predicted_same_group'}}.
COLUMN_OVERRIDES = {}
ALIASES = {
    'ui': ('tree_file', 'layout_file', 'ui_file', 'layout', 'ui', 'ui_id', 'layout_id', 'filename', 'file'),
    'id1': ('id_1', 'id1', 'node_id_1', 'node1_id', 'node_1', 'first_id', 'element_1', 'a'),
    'id2': ('id_2', 'id2', 'node_id_2', 'node2_id', 'node_2', 'second_id', 'element_2', 'b'),
    'participant': ('participant_id', 'participant', 'subject_id'),
    'rt': ('response_ms', 'response_time_ms', 'response_time'),
    'mean_answer': ('mean_answer', 'average_answer', 'avg_answer', 'answer'),
    'mean_rt': ('mean_response_ms', 'mean_response_time_ms', 'average_response_ms', 'avg_response_ms', 'mean_response_time', 'response_ms', 'response_time'),
    'iterations': ('iterations', 'mcmc_iterations', 'iteration_count', 'num_iterations', 'n_iterations', 'inference_iterations', 'iterations_to_stop', 'mean_iterations'),
}
ANSWER_ALIASES = {
    'truth': ('ground_truth', 'ground_truth_answer', 'true_answer', 'correct_answer', 'truth', 'answer', 'same_group', 'is_same_group', 'judgement', 'judgment', 'label'),
    'model': ('inferred_answer', 'inference_answer', 'model_answer', 'predicted_answer', 'prediction', 'predicted_same_group', 'inferred_same_group', 'answer', 'same_group', 'is_same_group', 'judgement', 'judgment'),
    'human': ('answer', 'response', 'human_answer', 'judgement', 'judgment'),
}


def read_rows(folder, source, fields):
    path = folder / FILES[source]
    with path.open(newline='', encoding='utf-8-sig') as f:
        reader = csv.DictReader(f)
        headers = reader.fieldnames or []
        columns = {}
        for field in fields:
            options = ANSWER_ALIASES[source] if field == 'answer' else ALIASES[field]
            override = COLUMN_OVERRIDES.get(source, {}).get(field)
            column = override or next((c for c in options if c in headers), None)
            if column not in headers:
                raise ValueError(f'{path.name}: no column for {field!r}. Headers: {headers}. '
                                 f'Set COLUMN_OVERRIDES[{source!r}][{field!r}] in the script.')
            columns[field] = column
        print(f'{path.name}: {columns}')
        rows = [{field: row[column] for field, column in columns.items()} for row in reader]
    if not rows:
        raise ValueError(f'{path.name} is empty.')
    return rows


def question(row):
    # Treat paths with the same basename as the same layout filename.
    ui = row['ui'].strip().replace('\\', '/').rsplit('/', 1)[-1]
    a, b = sorted((int(row['id1']), int(row['id2'])))
    if not ui or a == b:
        raise ValueError(f'Invalid question: {row}')
    return ui, a, b


def number(value, lower=0, upper=math.inf):
    x = float(value)
    if not math.isfinite(x) or not lower <= x <= upper:
        raise ValueError(f'Invalid numeric value: {value!r}')
    return x


def binary(value):
    x = number(value, 0, 1)
    if x not in (0, 1):
        raise ValueError(f'Expected a binary answer, got {value!r}')
    return int(x)


def unique_insert(mapping, key, value):
    if key in mapping:
        raise ValueError(f'Duplicate question (or participant/question): {key}')
    mapping[key] = value


def check_keys(expected, actual, label):
    missing, extra = set(expected) - set(actual), set(actual) - set(expected)
    if missing or extra:
        raise ValueError(f'{label}: {len(missing)} missing, {len(extra)} extra. '
                         f'Examples: missing={sorted(missing)[:3]}, extra={sorted(extra)[:3]}')


def pearson(xs, ys):
    # Pearson r is undefined if either variable is constant.
    if len(xs) < 2 or len(set(xs)) < 2 or len(set(ys)) < 2:
        return None
    return correlation(xs, ys)


def natural_key(s):
    return [int(p) if p.isdigit() else p.lower() for p in re.split(r'(\d+)', s)]


def write_csv(path, rows):
    with path.open('w', newline='', encoding='utf-8') as f:
        writer = csv.DictWriter(f, fieldnames=list(rows[0]))
        writer.writeheader()
        writer.writerows(rows)


def fmt(x):
    return 'undefined' if x is None else f'{x:.4f}'


def evaluate(folder, out):
    keys = ('ui', 'id1', 'id2')
    truth, model, iterations = {}, {}, defaultdict(set)
    for row in read_rows(folder, 'truth', (*keys, 'answer')):
        unique_insert(truth, question(row), binary(row['answer']))
    for row in read_rows(folder, 'model', (*keys, 'answer', 'iterations')):
        q = question(row)
        unique_insert(model, q, binary(row['answer']))
        iterations[q[0]].add(number(row['iterations']))
    check_keys(truth, model, 'Ground truth vs model questions')
    for ui, values in iterations.items():
        if len(values) != 1:
            raise ValueError(f'{ui}: MCMC iteration count must be constant across pairs; got {sorted(values)}')
    iterations = {ui: next(iter(values)) for ui, values in iterations.items()}

    human = defaultdict(dict)
    participant_questions = defaultdict(set)
    for row in read_rows(folder, 'human', (*keys, 'participant', 'answer', 'rt')):
        q, pid = question(row), row['participant'].strip()
        if not pid:
            raise ValueError('Missing participant ID.')
        unique_insert(human[q], pid, (binary(row['answer']), number(row['rt'])))
        participant_questions[pid].add(q)
    for pid, questions in participant_questions.items():
        check_keys(human, questions, f'Participant {pid}')
    avg = {}
    for row in read_rows(folder, 'average', (*keys, 'mean_answer', 'mean_rt')):
        unique_insert(avg, question(row), (number(row['mean_answer'], 0, 1), number(row['mean_rt'])))
    check_keys(human, avg, 'Raw vs averaged human questions')
    if set(human) - set(truth):
        raise ValueError(f'Human questions missing in ground truth/model: {sorted(set(human)-set(truth))[:5]}')
    # Catch stale averages or wrong question alignment. Allow reasonable CSV rounding.
    for q, responses in human.items():
        a, rt = avg[q]
        if not math.isclose(a, mean(x[0] for x in responses.values()), abs_tol=0.0005):
            raise ValueError(f'Average answer disagrees with raw answers for {q}')
        if not math.isclose(rt, mean(x[1] for x in responses.values()), abs_tol=0.5):
            raise ValueError(f'Average response time disagrees with raw times for {q}')

    all_uis = sorted({q[0] for q in truth}, key=natural_key)
    human_uis = sorted({q[0] for q in human}, key=natural_key)
    if len(all_uis) != 40 or len(human_uis) != 8:
        raise ValueError(f'Expected 40 model UIs and 8 human UIs; found {len(all_uis)} and {len(human_uis)}.')
    for ui in human_uis:
        if sum(q[0] == ui for q in human) != 10:
            raise ValueError(f'{ui}: expected exactly 10 human questions.')

    # 1. Model accuracy on all tested pairs across 40 generated UIs.
    all_rows = []
    for ui in all_uis:
        qs = [q for q in truth if q[0] == ui]
        all_rows.append({'tree_file': ui, 'n_questions': len(qs),
                         'model_accuracy': mean(model[q] == truth[q] for q in qs)})
    overall40 = mean(model[q] == truth[q] for q in truth)
    macro40 = mean(r['model_accuracy'] for r in all_rows)

    # 2–3. Compare humans and model on exactly the same 10 pairs per UI.
    human_rows = []
    for ui in human_uis:
        qs = sorted(q for q in human if q[0] == ui)
        correct = [answer == truth[q] for q in qs for answer, _ in human[q].values()]
        human_rows.append({
            'tree_file': ui,
            'n_questions': len(qs),
            'n_human_responses': len(correct),
            'human_accuracy': mean(correct),
            'model_accuracy': mean(model[q] == truth[q] for q in qs),
            'answer_pearson_r': pearson([avg[q][0] for q in qs], [model[q] for q in qs]),
            'mean_response_ms': mean(avg[q][1] for q in qs),
            'mcmc_iterations': iterations[ui],
        })
    qs = sorted(human)
    human_accuracy = mean(answer == truth[q] for q in qs for answer, _ in human[q].values())
    model_accuracy = mean(model[q] == truth[q] for q in qs)
    pooled_r = pearson([avg[q][0] for q in qs], [model[q] for q in qs])

    # 4. One response-time/iteration observation per UI (8 observations).
    time_r = pearson([r['mean_response_ms'] for r in human_rows],
                     [r['mcmc_iterations'] for r in human_rows])
    out.mkdir(parents=True, exist_ok=True)
    write_csv(out / 'model_accuracy_40_uis.csv', all_rows)
    write_csv(out / 'human_model_8_uis.csv', human_rows)
    write_csv(out / 'matched_questions.csv', [
        {'tree_file': q[0], 'id_1': q[1], 'id_2': q[2], 'ground_truth': truth[q],
         'model_answer': model[q], 'mean_human_answer': avg[q][0],
         'mean_response_ms': avg[q][1], 'mcmc_iterations': iterations[q[0]]}
        for q in qs
    ])
    summary = [
        f'Participants: {len(participant_questions)}',
        f'1. Model accuracy, 40 UIs ({len(truth)} pairs): {overall40:.2%}',
        f'   Equal-weight mean of 40 per-UI accuracies: {macro40:.2%}',
        f'2. Human accuracy, 8 UIs ({sum(map(len, human.values()))} responses): {human_accuracy:.2%}',
        f'   Model accuracy, same 80 pairs: {model_accuracy:.2%}',
        f'3. Pooled answer Pearson r, 80 pairs (additional): {fmt(pooled_r)}',
        f'4. Response time vs MCMC iterations Pearson r, 8 UIs: {fmt(time_r)}',
        '', 'Per-UI results:',
        'UI | Human accuracy | Model accuracy | Answer Pearson r | Mean RT (ms) | MCMC iterations',
    ]
    for r in human_rows:
        summary.append(f"{r['tree_file']} | {r['human_accuracy']:.2%} | {r['model_accuracy']:.2%} | "
                       f"{fmt(r['answer_pearson_r'])} | {r['mean_response_ms']:.1f} | {r['mcmc_iterations']:g}")
    summary.append('\nUndefined correlations indicate a constant input (not zero correlation).')
    report = '\n'.join(summary) + '\n'
    (out / 'summary.txt').write_text(report, encoding='utf-8')
    print('\n' + report + f'Output files: {out}')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--input-dir', type=Path, default=Path(__file__).resolve().parent)
    parser.add_argument('--output-dir', type=Path, default=None)
    args = parser.parse_args()
    evaluate(args.input_dir, args.output_dir or args.input_dir / 'evaluation_results')
