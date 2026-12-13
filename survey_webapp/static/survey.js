const instructionsScreen = document.getElementById("instructions-screen");
const surveyScreen = document.getElementById("survey-screen");
let treeTransitionScreen = document.getElementById("tree-transition-screen");
const completeScreen = document.getElementById("complete-screen");
const agreeButton = document.getElementById("agree-button");
let continueButton = document.getElementById("continue-button");
const yesButton = document.getElementById("yes-button");
const noButton = document.getElementById("no-button");
const progressText = document.getElementById("progress-text");
const pairProgressText = document.getElementById("pair-progress-text");
const completeStatus = document.getElementById("complete-status");
const canvas = document.getElementById("ui-canvas");
const context = canvas.getContext("2d");

const participantId =
  globalThis.crypto && crypto.randomUUID
    ? crypto.randomUUID()
    : `${Date.now()}-${Math.random().toString(16).slice(2)}`;

let uiQueue = [];
let uiIndex = 0;
let pairQueue = [];
let pairIndex = 0;
let currentTree = null;
let pendingNextUi = false;
let questionStartedAt = 0;
let questionDisplayedAt = "";
let answerLocked = false;

function ensureTransitionScreen() {
  if (!treeTransitionScreen) {
    treeTransitionScreen = document.createElement("main");
    treeTransitionScreen.id = "tree-transition-screen";
    treeTransitionScreen.className = "screen hidden";

    const card = document.createElement("section");
    card.className = "instructions-card transition-card";
    card.innerHTML =
      "<h1>Next UI</h1>" +
      "<p id=\"transition-text\">The next UI is ready.</p>" +
      "<button id=\"continue-button\" type=\"button\">Continue</button>";
    treeTransitionScreen.appendChild(card);
    document.body.appendChild(treeTransitionScreen);
  }

  if (!continueButton) {
    continueButton = treeTransitionScreen.querySelector("#continue-button");
  }
  return Boolean(treeTransitionScreen && continueButton);
}

ensureTransitionScreen();

function shuffled(items) {
  const copy = [...items];
  for (let index = copy.length - 1; index > 0; index -= 1) {
    const swapIndex = Math.floor(Math.random() * (index + 1));
    [copy[index], copy[swapIndex]] = [copy[swapIndex], copy[index]];
  }
  return copy;
}

function nodeDepth(nodeId, parentById) {
  let depth = 0;
  let current = nodeId;
  const visited = new Set();
  while (current !== undefined && parentById.has(current) && parentById.get(current) !== 0) {
    if (visited.has(current)) {
      break;
    }
    visited.add(current);
    current = parentById.get(current);
    depth += 1;
  }
  return depth;
}

function drawTree(tree, highlightedIds) {
  const canvasWidth = Number(tree.canvas?.length || 1920);
  const canvasHeight = Number(tree.canvas?.height || 1080);
  canvas.width = canvasWidth;
  canvas.height = canvasHeight;

  context.setTransform(1, 0, 0, 1, 0, 0);
  context.fillStyle = "#ffffff";
  context.fillRect(0, 0, canvasWidth, canvasHeight);

  const parentById = new Map(
    tree.nodes.map((node) => [node.id, node.parent_id])
  );
  const orderedNodes = [...tree.nodes].sort((a, b) => {
    const depthDifference =
      nodeDepth(a.id, parentById) - nodeDepth(b.id, parentById);
    return depthDifference || a.id - b.id;
  });

  for (const node of orderedNodes) {
    const x = node.center_x - node.length / 2;
    const y = node.center_y - node.height / 2;
    context.fillStyle = `rgb(${node.grayscale}, ${node.grayscale}, ${node.grayscale})`;
    context.fillRect(x, y, node.length, node.height);
  }

  context.lineWidth = 8;
  context.strokeStyle = "#1687ff";
  for (const node of orderedNodes) {
    if (!highlightedIds.has(node.id)) {
      continue;
    }
    const x = node.center_x - node.length / 2;
    const y = node.center_y - node.height / 2;
    context.strokeRect(x, y, node.length, node.height);
  }
}

function setAnswerButtonsDisabled(disabled) {
  yesButton.disabled = disabled;
  noButton.disabled = disabled;
}

async function postRecord(record) {
  try {
    await fetch("/api/responses", {
      method: "POST",
      headers: {"Content-Type": "application/json"},
      body: JSON.stringify({records: [record]}),
      keepalive: true,
    });
  } catch (error) {
    const pending = JSON.parse(localStorage.getItem("surveyPending") || "[]");
    pending.push(record);
    localStorage.setItem("surveyPending", JSON.stringify(pending));
  }
}

async function flushPendingRecords() {
  const pending = JSON.parse(localStorage.getItem("surveyPending") || "[]");
  if (pending.length === 0) {
    return;
  }
  try {
    const response = await fetch("/api/responses", {
      method: "POST",
      headers: {"Content-Type": "application/json"},
      body: JSON.stringify({records: pending}),
    });
    if (response.ok) {
      localStorage.removeItem("surveyPending");
    }
  } catch (error) {
    // Pending records remain in localStorage for a later submission attempt.
  }
}

async function loadJson(url) {
  const response = await fetch(url, {cache: "no-store"});
  if (!response.ok) {
    throw new Error(`Request failed: ${response.status} ${url}`);
  }
  return response.json();
}

async function startSurvey() {
  instructionsScreen.classList.add("hidden");
  surveyScreen.classList.remove("hidden");
  const manifest = await loadJson("/api/trees");
  uiQueue = shuffled(manifest.trees);
  const pairCounts = new Set(uiQueue.map((ui) => ui.count));
  if (pairCounts.size !== 1) {
    throw new Error("All trees must have the same number of generated pairs.");
  }
  uiIndex = 0;
  await showNextUi();
}

async function showNextUi() {
  if (uiIndex >= uiQueue.length) {
    surveyScreen.classList.add("hidden");
    treeTransitionScreen.classList.add("hidden");
    completeScreen.classList.remove("hidden");
    await flushPendingRecords();
    completeStatus.textContent =
      `Participant ID: ${participantId}`;
    return;
  }

  const ui = uiQueue[uiIndex];
  progressText.textContent =
    `UI ${uiIndex + 1} of ${uiQueue.length}`;
  currentTree = await loadJson(`/api/tree/${encodeURIComponent(ui.file)}`);
  const pairPayload = await loadJson(
    `/api/pairs/${encodeURIComponent(ui.pairFile)}`
  );
  pairQueue = shuffled(pairPayload.pairs);
  pairIndex = 0;
  showNextPair();
}

function showNextPair() {
  if (pairIndex >= pairQueue.length) {
    uiIndex += 1;
    if (uiIndex < uiQueue.length) {
      surveyScreen.classList.add("hidden");
      if (ensureTransitionScreen()) {
        treeTransitionScreen.classList.remove("hidden");
        const transitionText = treeTransitionScreen.querySelector("#transition-text");
        if (transitionText) {
          transitionText.textContent =
            `Please continue to UI ${uiIndex + 1} of ${uiQueue.length}.`;
        }
        pendingNextUi = true;
        continueButton.disabled = false;
      } else {
        pendingNextUi = false;
        surveyScreen.classList.remove("hidden");
        showNextUi();
      }
    } else {
      showNextUi();
    }
    return;
  }

  const pair = pairQueue[pairIndex];
  pairProgressText.textContent =
    `Question ${pairIndex + 1} of ${pairQueue.length}`;
  drawTree(currentTree, new Set([pair.id_1, pair.id_2]));
  answerLocked = false;
  setAnswerButtonsDisabled(false);
  questionStartedAt = performance.now();
  questionDisplayedAt = new Date().toISOString();
}

async function answer(answer) {
  if (answerLocked) {
    return;
  }
  answerLocked = true;
  setAnswerButtonsDisabled(true);

  const pair = pairQueue[pairIndex];
  const ui = uiQueue[uiIndex];
  const responseMs = Math.round(performance.now() - questionStartedAt);
  const record = {
    participant_id: participantId,
    tree_file: ui.file,
    pair_index: pairIndex,
    id_1: pair.id_1,
    id_2: pair.id_2,
    answer,
    response_ms: responseMs,
    displayed_at: questionDisplayedAt,
    submitted_at: new Date().toISOString(),
  };
  void postRecord(record);

  pairIndex += 1;
  showNextPair();
}

agreeButton.addEventListener("click", () => {
  agreeButton.disabled = true;
  startSurvey().catch((error) => {
    agreeButton.disabled = false;
    document.getElementById("instructions-text").textContent =
      `Could not start the survey: ${error.message}`;
  });
});
yesButton.addEventListener("click", () => answer("yes"));
noButton.addEventListener("click", () => answer("no"));
continueButton.addEventListener("click", () => {
  if (!pendingNextUi) {
    return;
  }
  pendingNextUi = false;
  continueButton.disabled = true;
  treeTransitionScreen.classList.add("hidden");
  surveyScreen.classList.remove("hidden");
  showNextUi().catch((error) => {
    surveyScreen.classList.add("hidden");
    treeTransitionScreen.classList.remove("hidden");
    document.getElementById("transition-text").textContent =
      `Could not load the next UI: ${error.message}`;
    continueButton.disabled = false;
  });
});