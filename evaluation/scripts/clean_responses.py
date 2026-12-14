import argparse
import csv
from collections import defaultdict
from pathlib import Path


def read_rows(input_path):
    with input_path.open("r", newline="", encoding="utf-8-sig") as handle:
        reader = csv.DictReader(handle)
        required = {
            "participant_id",
            "tree_file",
            "pair_index",
            "id_1",
            "id_2",
            "answer",
        }
        missing = required - set(reader.fieldnames or [])
        if missing:
            raise ValueError(
                "Missing required CSV columns: " + ", ".join(sorted(missing))
            )
        return reader.fieldnames, list(reader)


def complete_participants(rows, expected_layouts, pairs_per_tree):
    grouped = defaultdict(list)
    for row in rows:
        grouped[row["participant_id"]].append(row)

    complete = set()
    incomplete_counts = {}

    expected_layout_set = set(expected_layouts)
    expected_indices = set(range(pairs_per_tree))

    for participant_id, participant_rows in grouped.items():
        answered_layouts = set()
        coverage = {}
        duplicate_or_invalid = False

        for layout in expected_layout_set:
            layout_rows = [
                row for row in participant_rows
                if row["tree_file"] == layout
            ]
            indices = set()
            for row in layout_rows:
                try:
                    pair_index = int(row["pair_index"])
                except (TypeError, ValueError):
                    duplicate_or_invalid = True
                    continue

                if row["answer"].strip().lower() not in {"yes", "no"}:
                    duplicate_or_invalid = True

                if pair_index in indices:
                    duplicate_or_invalid = True
                indices.add(pair_index)

            coverage[layout] = len(indices)
            if indices == expected_indices:
                answered_layouts.add(layout)

        extra_layout_rows = [
            row for row in participant_rows
            if row["tree_file"] not in expected_layout_set
        ]
        if extra_layout_rows:
            duplicate_or_invalid = True

        if (
            answered_layouts == expected_layout_set
            and not duplicate_or_invalid
            and len(participant_rows) == pairs_per_tree * len(expected_layout_set)
        ):
            complete.add(participant_id)
        else:
            incomplete_counts[participant_id] = coverage

    return complete, incomplete_counts


def main():
    script_dir = Path(__file__).resolve().parent
    parser = argparse.ArgumentParser(
        description="Keep only participants who answered every survey question."
    )
    parser.add_argument(
        "--input",
        type=Path,
        default=script_dir / "responses.csv",
    )
    parser.add_argument(
        "--output",
        type=Path,
        default=script_dir / "responses_cleaned.csv",
    )
    parser.add_argument(
        "--pairs-per-tree",
        type=int,
        default=10,
    )
    parser.add_argument(
        "--layouts",
        nargs="+",
        default=None,
        help="Expected layout filenames. Defaults to layout names found in the input.",
    )
    args = parser.parse_args()

    if args.pairs_per_tree < 1:
        parser.error("--pairs-per-tree must be at least 1")

    fieldnames, rows = read_rows(args.input)
    layouts = args.layouts
    if layouts is None:
        layouts = sorted(
            {
                row["tree_file"].strip()
                for row in rows
                if row["tree_file"].strip()
            }
        )

    complete, incomplete_counts = complete_participants(
        rows,
        layouts,
        args.pairs_per_tree,
    )

    cleaned_rows = [
        row for row in rows
        if row["participant_id"] in complete
    ]

    args.output.parent.mkdir(parents=True, exist_ok=True)
    with args.output.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=fieldnames)
        writer.writeheader()
        writer.writerows(cleaned_rows)

    print(f"Expected layouts: {len(layouts)}")
    print(f"Pairs per layout: {args.pairs_per_tree}")
    print(f"Complete participants: {len(complete)}")
    print(f"Removed participants: {len(incomplete_counts)}")
    print(f"Retained rows: {len(cleaned_rows)}")
    print(f"Cleaned CSV: {args.output.resolve()}")


if __name__ == "__main__":
    main()
