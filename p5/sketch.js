let layout;

function preload() {
  layout = loadJSON(`./layout.json?cache=${Date.now()}`);
}

function setup() {
  const canvasLength = layout.canvas.length;
  const canvasHeight = layout.canvas.height;

  const canvas = createCanvas(canvasLength, canvasHeight);
  canvas.parent("canvas-container");

  pixelDensity(1);
  noLoop();

  const status = document.getElementById("layout-status");
  if (status) {
    status.remove();
  }

  drawLayout();
}

function drawLayout() {
  background(255);

  for (const node of layout.nodes) {
    fill(node.grayscale);
    noStroke();
    rect(
      node.center_x - node.length / 2,
      node.center_y - node.height / 2,
      node.length,
      node.height
    );
  }
}

function windowResized() {
  resizeCanvas(layout.canvas.length, layout.canvas.height);
  drawLayout();
}
