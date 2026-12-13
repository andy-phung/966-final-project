# UI Grouping Survey

This folder contains a static HTML/CSS/JavaScript survey with a minimal Flask
server for serving trees and recording responses.

## Prepare instructions

Put the experiment paragraph in the empty `id="instructions-text"` paragraph
in `templates/index.html`. Keep the text in that element.

## Prepare trees and pair lists

Place 8–10 tree JSON files in `trees_and_pairs/`. Each tree JSON should contain:

```json
{
  "canvas": {"length": 1920, "height": 1080},
  "nodes": [
    {"id": 1, "parent_id": 0, "center_x": 960, "center_y": 540,
     "length": 800, "height": 400, "grayscale": 255}
  ]
}
```

Generate the random pair files:

```powershell
python generate_pairs.py --n 10 --seed 1234
```

This creates one `<tree-name>.pairs.json` file beside each tree. Top-level nodes
with `parent_id == 0` are excluded.

The requested `--n` value must be even. Half of the pairs will share an
immediate non-root parent; half will have different or missing shared parents.

The pair files have this format:

```json
{
  "tree": "layout.json",
  "count": 10,
  "pairs": [
    {"id_1": 3, "id_2": 8}
  ]
}
```

Every tree must have the same number of pairs. The app randomizes tree order and
pair order for each participant.

## Run locally

```powershell
python -m pip install -r requirements.txt
python app.py
```

Open `http://localhost:8000`.

## Response data

Each answer is appended immediately to `responses/responses.jsonl`.

Download JSON Lines:

```text
/api/responses.jsonl
```

Download CSV:

```text
/api/responses.csv
```

Set `SURVEY_ADMIN_TOKEN` and send the matching
`X-Survey-Admin-Token` header to require a token for downloads.

Example:

```powershell
curl -H "X-Survey-Admin-Token: your-token" ^
  http://localhost:8000/api/responses.csv ^
  --output responses.csv
```

## DigitalOcean deployment

Build and deploy the `survey_webapp` directory as a Docker service. Set:

- `PORT=8080`
- `SURVEY_DATA_DIR=/data/responses`
- `SURVEY_ADMIN_TOKEN=<a-long-random-secret>`

Mount a persistent volume at `/data`. The Dockerfile already reads
`SURVEY_DATA_DIR` and exposes port 8080.

For GitHub Actions deployment, add these repository secrets:

- `DROPLET_HOST`: the Droplet public IPv4 address
- `DROPLET_USER`: normally `root`
- `DROPLET_SSH_PORT`: usually `22`
- `DROPLET_REPO_PATH`: the absolute repository path, for example `/opt/966_final`
- `DROPLET_SSH_KEY`: the full contents of the private SSH key

The workflow is at `.github/workflows/deploy.yml`.

For repeated server restarts, verify that `/data/responses/responses.jsonl`
remains on the mounted volume.