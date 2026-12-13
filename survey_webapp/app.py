import csv
import json
import os
from pathlib import Path
from threading import Lock

from flask import Flask, jsonify, render_template, request, send_file

BASE_DIR = Path(__file__).resolve().parent
TREES_DIR = BASE_DIR / "trees_and_pairs"
DATA_DIR = Path(os.environ.get("SURVEY_DATA_DIR", BASE_DIR / "responses"))
DATA_DIR.mkdir(parents=True, exist_ok=True)
RESPONSE_LOG = DATA_DIR / "responses.jsonl"
WRITE_LOCK = Lock()

app = Flask(__name__, template_folder="templates", static_folder="static")
app.config["TEMPLATES_AUTO_RELOAD"] = True
app.jinja_env.auto_reload = True


@app.after_request
def disable_cache(response):
    if request.path == "/" or request.path.startswith("/static/") or request.path.startswith("/api/"):
        response.headers["Cache-Control"] = "no-store, no-cache, must-revalidate, max-age=0"
        response.headers["Pragma"] = "no-cache"
    return response


def pair_file_for(tree_name):
    stem = Path(tree_name).stem
    candidates = (
        TREES_DIR / f"{stem}.pairs.json",
        TREES_DIR / f"{stem}_pairs.json",
        TREES_DIR / "pairs" / f"{stem}.json",
    )
    for candidate in candidates:
        if candidate.is_file():
            return candidate
    return None


@app.get("/")
def index():
    return render_template("index.html")


@app.get("/health")
def health():
    return jsonify({"status": "ok"})


@app.get("/api/trees")
def trees():
    result = []
    for tree_path in sorted(TREES_DIR.glob("*.json")):
        if tree_path.name.endswith(".pairs.json"):
            continue
        pair_path = pair_file_for(tree_path.name)
        if pair_path is None:
            continue
        try:
            tree = json.loads(tree_path.read_text(encoding="utf-8"))
            pair_payload = json.loads(pair_path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError) as error:
            return jsonify({"error": f"Invalid survey file: {error}"}), 500
        pairs = pair_payload.get("pairs", [])
        if pairs:
            result.append({
                "file": tree_path.name,
                "pairFile": pair_path.relative_to(TREES_DIR).as_posix(),
                "count": len(pairs),
                "canvas": tree.get("canvas", {}),
            })
    if not result:
        return jsonify({
            "error": "No tree/pair file pairs found.",
            "trees": [],
        }), 404
    return jsonify({"trees": result})


@app.get("/api/tree/<path:filename>")
def tree(filename):
    tree_path = (TREES_DIR / filename).resolve()
    if TREES_DIR.resolve() not in tree_path.parents:
        return jsonify({"error": "Invalid tree path"}), 400
    if not tree_path.is_file():
        return jsonify({"error": "Tree not found"}), 404
    try:
        return jsonify(json.loads(tree_path.read_text(encoding="utf-8")))
    except json.JSONDecodeError as error:
        return jsonify({"error": f"Invalid tree JSON: {error}"}), 500


@app.get("/api/pairs/<path:filename>")
def pairs(filename):
    pair_path = (TREES_DIR / filename).resolve()
    if TREES_DIR.resolve() not in pair_path.parents:
        return jsonify({"error": "Invalid pair path"}), 400
    if not pair_path.is_file():
        return jsonify({"error": "Pair file not found"}), 404
    try:
        return jsonify(json.loads(pair_path.read_text(encoding="utf-8")))
    except json.JSONDecodeError as error:
        return jsonify({"error": f"Invalid pair JSON: {error}"}), 500


def authorized_export():
    required = os.environ.get("SURVEY_ADMIN_TOKEN")
    if not required:
        return True
    return request.headers.get("X-Survey-Admin-Token") == required


@app.post("/api/responses")
def responses():
    payload = request.get_json(silent=True)
    if not isinstance(payload, dict):
        return jsonify({"error": "Missing JSON response"}), 400
    records = payload.get("records")
    if not isinstance(records, list):
        records = [payload]

    with WRITE_LOCK:
        with RESPONSE_LOG.open("a", encoding="utf-8") as handle:
            for record in records:
                if isinstance(record, dict):
                    handle.write(json.dumps(record, ensure_ascii=False) + "\n")
    return jsonify({"saved": len(records)})


@app.get("/api/responses.jsonl")
def responses_jsonl():
    if not authorized_export():
        return jsonify({"error": "Unauthorized"}), 401
    if not RESPONSE_LOG.exists():
        RESPONSE_LOG.touch()
    return send_file(RESPONSE_LOG, mimetype="application/x-ndjson", as_attachment=True)


@app.get("/api/responses.csv")
def responses_csv():
    if not authorized_export():
        return jsonify({"error": "Unauthorized"}), 401
    csv_path = DATA_DIR / "responses.csv"
    fieldnames = [
        "participant_id", "tree_file", "pair_index", "id_1", "id_2",
        "answer", "response_ms", "displayed_at", "submitted_at",
    ]
    with WRITE_LOCK:
        with csv_path.open("w", newline="", encoding="utf-8") as handle:
            writer = csv.DictWriter(handle, fieldnames=fieldnames)
            writer.writeheader()
            if RESPONSE_LOG.exists():
                for line in RESPONSE_LOG.read_text(encoding="utf-8").splitlines():
                    if line:
                        record = json.loads(line)
                        writer.writerow({
                            key: record.get(key, "")
                            for key in fieldnames
                        })
    return send_file(csv_path, mimetype="text/csv", as_attachment=True)


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=int(os.environ.get("PORT", "8000")))