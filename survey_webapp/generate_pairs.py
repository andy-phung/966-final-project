import argparse
import json
import random
from itertools import combinations
from pathlib import Path


def load_tree(path):
    with path.open("r", encoding="utf-8") as handle:
        tree = json.load(handle)
    if "nodes" not in tree:
        raise ValueError(f"{path.name}: missing 'nodes'")
    return tree


def generate_pairs(tree, count, rng):
    if count % 2 != 0:
        raise ValueError(
            f"{count} pairs cannot be split exactly in half "
            "(N/2 yes and N/2 no)."
        )

    nodes_by_id = {
        int(node["id"]): node
        for node in tree["nodes"]
    }
    eligible = [
        node_id
        for node_id, node in nodes_by_id.items()
        if int(node.get("parent_id", -1)) != 0
    ]

    same_parent = []
    different_parent = []
    for id_1, id_2 in combinations(sorted(set(eligible)), 2):
        parent_1 = int(nodes_by_id[id_1].get("parent_id", -1))
        parent_2 = int(nodes_by_id[id_2].get("parent_id", -1))
        pair = {"id_1": id_1, "id_2": id_2}
        if parent_1 != 0 and parent_1 == parent_2:
            same_parent.append(pair)
        else:
            different_parent.append(pair)

    required_per_category = count // 2
    if len(same_parent) < required_per_category:
        raise ValueError(
            f"Only {len(same_parent)} same-parent pairs are available; "
            f"{required_per_category} are required."
        )
    if len(different_parent) < required_per_category:
        raise ValueError(
            f"Only {len(different_parent)} different-parent pairs are "
            f"available; {required_per_category} are required."
        )

    rng.shuffle(same_parent)
    rng.shuffle(different_parent)
    pairs = (
        same_parent[:required_per_category]
        + different_parent[:required_per_category]
    )
    rng.shuffle(pairs)
    return pairs


def main():
    parser = argparse.ArgumentParser(
        description="Generate random node-pair lists for survey trees."
    )
    parser.add_argument(
        "--folder",
        default=Path(__file__).resolve().parent / "trees_and_pairs",
        type=Path,
    )
    parser.add_argument("--n", "--count", dest="count", type=int, default=10)
    parser.add_argument("--seed", type=int, default=None)
    args = parser.parse_args()
    if args.count < 1:
        parser.error("--n must be positive")

    rng = random.Random(args.seed)
    folder = args.folder.resolve()
    tree_paths = sorted(
        path
        for path in folder.glob("*.json")
        if not path.name.endswith(".pairs.json")
    )
    if not tree_paths:
        raise ValueError(f"No tree JSON files found in {folder}")

    for tree_path in tree_paths:
        tree = load_tree(tree_path)
        pairs = generate_pairs(tree, args.count, rng)
        output_path = folder / f"{tree_path.stem}.pairs.json"
        payload = {
            "tree": tree_path.name,
            "count": args.count,
            "seed": args.seed,
            "same_parent_count": args.count // 2,
            "different_parent_count": args.count // 2,
            "pairs": pairs,
        }
        with output_path.open("w", encoding="utf-8") as handle:
            json.dump(payload, handle, indent=2)
            handle.write("\n")
        print(f"Wrote {args.count} pairs to {output_path}")


if __name__ == "__main__":
    main()