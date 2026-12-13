import json
from pathlib import Path


folder = Path(__file__).resolve().parent / "trees_and_pairs"

for pair_path in sorted(folder.glob("*.pairs.json")):
    tree_path = pair_path.with_name(pair_path.name.removesuffix(".pairs.json") + ".json")
    if not tree_path.is_file():
        continue
    tree = json.loads(tree_path.read_text(encoding="utf-8"))
    pair_payload = json.loads(pair_path.read_text(encoding="utf-8"))
    nodes = {int(node["id"]): node for node in tree["nodes"]}

    same = 0
    for pair in pair_payload["pairs"]:
        first = nodes[pair["id_1"]]
        second = nodes[pair["id_2"]]
        if (
            int(first.get("parent_id", -1)) != 0
            and int(first["parent_id"]) == int(second["parent_id"])
        ):
            same += 1

    total = len(pair_payload["pairs"])
    expected = total // 2
    if same != expected:
        raise AssertionError(
            f"{tree_path.name}: same={same}, different={total - same}, "
            f"expected={expected}/{expected}"
        )
    print(f"{tree_path.name}: same={same}, different={total - same}")
