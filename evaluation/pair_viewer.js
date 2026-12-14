const layoutSelect = document.getElementById("layout-select");
const pairSelect = document.getElementById("pair-select");
const canvas = document.getElementById("layout-canvas");
const context = canvas.getContext("2d");

let currentLayout = null;
let currentPairs = null;

function layoutNumber(filename) {
  const match = /^layout(\d+)\.json$/i.exec(filename);
  return match ? Number(match[1]) : Number.MAX_SAFE_INTEGER;
}

async function loadJson(url) {
  const response = await fetch(url, {cache: "no-store"});
  if (!response.ok) {
    throw new Error(`Could not load ${url}: ${response.status}`);
  }
  return response.json();
}

function populateLayoutSelect() {
  for (let index = 1; index <= 40; index += 1) {
    const option = document.createElement("option");
    option.value = `layout${index}.json`;
    option.textContent = `layout${index}.json`;
    layoutSelect.appendChild(option);
  }
}

function populatePairSelect() {
  pairSelect.textContent = "";
  if (!currentPairs || !Array.isArray(currentPairs.pairs)) {
    return;
  }

  currentPairs.pairs.forEach((pair, index) => {
    const option = document.createElement("option");
    option.value = String(index);
    option.textContent =
      `Pair ${index + 1}: ${pair.id_1} and ${pair.id_2}`;
    pairSelect.appendChild(option);
  });
}

function drawLayout() {
  if (!currentLayout) {
    return;
  }

  const canvasLength = Number(currentLayout.canvas?.length || 1920);
  const canvasHeight = Number(currentLayout.canvas?.height || 1080);
  canvas.width = canvasLength;
  canvas.height = canvasHeight;

  context.setTransform(1, 0, 0, 1, 0, 0);
  context.fillStyle = "#ffffff";
  context.fillRect(0, 0, canvasLength, canvasHeight);

  let highlightedIds = new Set();
  if (currentPairs?.pairs?.length) {
    const pair = currentPairs.pairs[Number(pairSelect.value) || 0];
    if (pair) {
      highlightedIds = new Set([pair.id_1, pair.id_2]);
    }
  }

  const parentById = new Map(
    currentLayout.nodes.map((node) => [node.id, node.parent_id])
  );

  function depth(nodeId) {
    let value = 0;
    let current = nodeId;
    const visited = new Set();
    while (
      parentById.has(current) &&
      parentById.get(current) !== 0 &&
      !visited.has(current)
    ) {
      visited.add(current);
      current = parentById.get(current);
      value += 1;
    }
    return value;
  }

  const nodes = [...currentLayout.nodes].sort((first, second) =>
    depth(first.id) - depth(second.id) || first.id - second.id
  );

  for (const node of nodes) {
    const x = node.center_x - node.length / 2;
    const y = node.center_y - node.height / 2;
    context.fillStyle =
      `rgb(${node.grayscale}, ${node.grayscale}, ${node.grayscale})`;
    context.fillRect(x, y, node.length, node.height);
  }

  context.lineWidth = 8;
  context.strokeStyle = "#1687ff";
  for (const node of nodes) {
    if (!highlightedIds.has(node.id)) {
      continue;
    }
    const x = node.center_x - node.length / 2;
    const y = node.center_y - node.height / 2;
    context.strokeRect(x, y, node.length, node.height);
  }
}

async function updateLayout() {
  const filename = layoutSelect.value;
  currentLayout = await loadJson(`./layouts_to_test_on/${filename}`);
  currentPairs = await loadJson(
    `./layouts_to_test_on/${filename.replace(".json", ".pairs.json")}`
  );
  populatePairSelect();
  drawLayout();
}

layoutSelect.addEventListener("change", () => {
  updateLayout().catch((error) => {
    window.alert(error.message);
  });
});

pairSelect.addEventListener("change", drawLayout);

populateLayoutSelect();
layoutSelect.value = "layout1.json";
updateLayout().catch((error) => {
  window.alert(error.message);
});
