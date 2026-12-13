# Project specification — Generative UI model

## 1. Objective and scope

Implement a probabilistic generative model in Julia using Gen.jl that generates simplified, hierarchical UI layouts. These layouts will eventually be used to investigate human perceptual grouping and probabilistic reconstruction of UI hierarchies.

Implement only the forward generative model, its data structures, rendering/export utilities, and basic validation in this stage. Do not implement MCMC inference, the human experiment, or statistical evaluation yet. However, design the model so that it can later be conditioned on observed rectangle attributes and used with Gen's built-in Metropolis–Hastings inference.

The generative model represents an observer's statistical expectations about UIs based on previous visual experience. It should generate layouts with varying degrees of adherence to Gestalt grouping principles, rather than enforce those principles absolutely.

## 2. Core representation

- The screen has a fixed horizontal 16:9 aspect ratio. Use a configurable resolution, such as 1920 × 1080.
- Every non-root node is represented by a rectangle, including internal nodes (containers) and leaf nodes. Rectangles are abstract stand-ins for UI elements, text, panels, controls, etc. Do not introduce semantic UI component types at this stage.
- The screen itself is a special root node, not an experimental rectangle. It has ID 0.
- Each rectangle has a unique, stable ID and exactly one parent. The root has ID 0.
- Maximum depth is 3, counting the top-level rectangles as depth 1.
- Each node has the following attributes:
  - `id`
  - `parent_id`
  - `center_x`, `center_y`: absolute screen coordinates of the rectangle center
  - `length`, `height`
  - `grayscale`: grayscale palette value or index (use one convention consistently)
- Children may be represented with a derived adjacency list or tree; do not maintain two independently editable versions of the hierarchy.

## 3. Forward generative process

Generate the hierarchy first, then assign visual attributes. The entire process is probabilistic wherever random decisions are specified below. Deterministic calculations are permitted and encouraged where appropriate.

### 3.1 Sample the tree structure

1. Sample `N_top`, the number of initial top-level rectangles, from 2 through 3.
2. Sample a total node count `N` uniformly from 12 through 20 inclusive.
3. Begin with the `N_top` top-level nodes, all parented to the screen root.
4. Randomly expand the tree. The intended approach is to iterate through leaves and add nodes with a configurable probability. A node should be able to acquire multiple children, so that the result contains branching groups rather than predominantly chains.
5. If an addition would exceed depth 3, add the new node as a sibling of the target leaf instead (i.e. under the target leaf's parent).
6. Stop at the sampled node budget or according to a clearly defined termination rule. Ensure the expansion terminates even if no nodes are added during a pass.

The result is a sampled tree, not a manually supplied hierarchy. All parent relationships, the number of nodes, and the depth/branching structure should vary between generated UIs.

**Gen compatibility:** represent actual parent assignments as explicit traced random choices wherever feasible, e.g. `(:parent, id)`. An equivalent implementation may sample an eligible parent ID at each growth step rather than a Boolean followed by a deterministic parent assignment. Make any change to the intended growth prior explicit. Do not generate an arbitrary parent array with cycles and then silently repair it. If conditioning on a fixed observed node count later, support a fixed-count mode or clearly separate count sampling from the conditional layout model.

### 3.2 Assign top-level rectangles using random screen subdivisions

Partition the full screen into `N_top` rectangular regions using `N_top - 1` successive binary splits.

For each split:

- Randomly select one of the existing rectangular regions.
- Randomly choose a vertical or horizontal split.
- Sample the split fraction uniformly between 0.30 and 0.70 along the relevant dimension of the selected region.
- Exactly `N_top` rectangles result after `N_top - 1` splits. Vertical and horizontal splits may alternate, so layouts need not consist entirely of rows or entirely of columns.
- Replace that region with the two resulting rectangles.

Associate the final regions with the top-level nodes. Their nominal center coordinates and dimensions are determined by these subdivisions. Set all top-level rectangle grayscale values to white (255).

Keep region selection, orientation, and split fractions probabilistic/traced if they belong to the Gen model. Exact subdivision geometry is useful for rendering, but see section 5 for how observed attributes must be represented if they will be conditioned on later.

### 3.3 Assign descendant geometry in topological order

Traverse the completed tree from top-level nodes down to leaves. Process each parent and its immediate children as one group. The parent's actual sampled geometry must be available before assigning its children's geometry.

For a parent with `k` immediate children:

1. Determine the nominal arrangement direction from the parent's actual dimensions:
   - If length >= height, arrange children horizontally.
   - Otherwise, arrange children vertically.
   - This direction is a deterministic consequence of the parent's actual dimensions and is not a random choice.
2. Sample a shared base spacing for this sibling group, conditional on the parent's longer dimension. Smaller proportional gaps should be more probable than larger gaps. For example, use a positive bounded distribution concentrated near a configurable small percentage of the parent dimension. The sampled spacing is a group-level latent variable, not an independent spacing sample for every child.
3. Calculate nominal child dimensions along the arrangement axis from the available parent length after accounting for gaps and any margins. Use the same nominal dimension for siblings unless specified otherwise.
4. Calculate the nominal child dimension on the cross axis as a configurable fixed fraction of the parent's cross-axis dimension.
5. Calculate nominal child positions for the arrangement, with consistent baseline alignment (e.g. centered on the cross axis). Define a deterministic sibling order or sample/trace it explicitly if randomized. Do not accidentally use the ground-truth traversal order as information in a future inference input.
6. Sample actual child positions and dimensions around these nominal values using the randomization described in section 4.
7. Store the actual attributes, then recursively process descendants using those attributes, not the parent's nominal geometry.

One-dimensional horizontal/vertical arrangements are the intended scope here. Do not add the earlier optional randomized multi-row grid scheme unless explicitly requested.

Use configurable sensible bounds on spacing, margins, and dimensions. Avoid nonpositive dimensions. Large deviations may weaken visual grouping and may create occasional imperfect layouts; do not silently clamp or repair sampled values in a way that makes the exported observations differ from the traced variables.

### 3.4 Assign colors

- Use a fixed grayscale palette, including white. Keep palette values and probabilities configurable.
- Top-level nodes are white.
- For each non-root parent, sample a shared nominal child color from the palette, conditional on the actual parent color. High figure/ground contrast should be more probable than low contrast, but low contrast should remain possible.
- Each child usually follows its sibling group's nominal color, but occasionally deviates from it. The deviation may be substantial.
- An internal child's actual sampled color becomes the parent color used when assigning the colors of its own children.

A categorical distribution over the palette is appropriate. A shared base color followed by individual deviations allows figure/ground contrast and sibling similarity to vary separately.

## 4. Gestalt randomization

The model should vary adherence to these four principles across generated layouts and groups. Strong adherence should generally be more likely than weak adherence, but visibly ambiguous or misleading arrangements should also occur.

| Principle | Model implementation |
|---|---|
| Proximity | Shared base spacing sampled relative to the parent dimensions; smaller gaps generally more probable. |
| Figure/ground | Child color distribution biased toward contrast with the parent color. |
| Similarity | Common nominal sibling dimensions and color, with occasional substantial size/color deviations. |
| Alignment | Common arrangement axis and nominal positions, with occasional substantial horizontal/vertical offsets and deviations in individual gaps. |

The implementation uses the following initial tuning:

- Shared spacing is between 0.005 and 0.10 of the parent's longer dimension. It is in the small-spacing range with probability 0.95 and in the larger range with probability 0.05.
- Figure/ground is a categorical child color mixture with contrast strongly favored and a 0.05 palette-wide deviation probability.
- Length, height, horizontal alignment, vertical alignment, and individual gaps each have independent 0.05 wide-deviation flags. Their narrow deviations are small and their wide deviations remain noticeably larger.
- This intentionally makes weak Gestalt adherence common enough to observe, rather than using a nearly deterministic prototype.

For each relevant property of each non-top-level node, a small or negligible deviation should be likely and a large deviation unlikely. An example implementation is a narrow/wide noise mixture or a sampled deviation flag followed by a narrow or wide distribution around the nominal attribute. A simple normal distribution is acceptable for an initial prototype if it produces enough variation.

Use nonzero baseline noise for continuous observed attributes where practical, so that alternative hierarchies need not reproduce an exact deterministic coordinate to have nonzero likelihood.

Use a single coherent geometry perturbation scheme: for example, jitter nominal positions to create individual alignment and gap deviations rather than accidentally applying the same deviation twice. Document how deviations propagate when an internal node is itself a parent.

Record sampled spacing, contrast, noise settings, and/or realized normalized visual deviations as evaluation metadata. This metadata is for later analysis of Gestalt adherence, not information that the inference algorithm should be given.

## 5. Required probabilistic-programming structure (Gen.jl)

Use a Gen `@gen` function for the probabilistic model. All actual stochastic choices belonging to the model should use `@trace` with meaningful, unique addresses, rather than untracked `rand()` calls inside the model.

The conceptual joint distribution is:

`P(tree, layout_parameters, visible_attributes)`

The hierarchy and any unobserved intermediate random choices are latent. The actual geometry and colors of every visible rectangle, including internal containers, are observations in the eventual inference task.

Important distinction: it is not necessary for every field returned by the model to be a traced random choice. Deterministic calculations and derived tree structures are fine. However, final observed attributes must be represented in a way that Gen can condition on and score under alternative parent assignments.

For example, prefer:

```julia
expected_center_x = calculate_nominal_center_x(parent, spacing, child_index)
center_x = @trace(normal(expected_center_x, sigma_x), (:center_x, id))
```

rather than only tracing `dx ~ normal(0, sigma_x)` and returning `expected_center_x + dx` as an untraced deterministic observation. Both generate equivalent positions in this simple example, but the former allows direct conditioning on `(:center_x, id)`.

Illustrative addresses:

```text
(:parent, id)      # latent parent assignment
(:spacing, id)     # latent shared spacing for a group, when applicable
(:base_color, id)  # latent shared nominal color, when applicable
(:center_x, id)    # observable
(:center_y, id)    # observable
(:length, id)      # observable
(:height, id)      # observable
(:grayscale, id)   # observable grayscale value, if sampled
```

These are illustrative, not mandatory exact names. If using Gen's hierarchical address syntax instead, keep the same logical identity convention throughout.

Observed node IDs and attribute addresses must remain stable when the hypothetical hierarchy changes. Avoid addresses derived from a node's depth or path through the tree. Do not rely on a creation-order ID convention to reveal parent relationships to inference: distinguish arbitrary observable rectangle identity from latent generation order if the structural prior uses an ordered growth procedure.

Top-level subdivisions require particular care: if coordinates are deterministic consequences of traced splits, merely returning them does not expose an observation likelihood. One practical approach is to trace final top-level coordinates/dimensions with small observation noise around the nominal subdivision geometry. If exact deterministic partitions are essential, document the different conditioning strategy that will be required. White top-level colors can be deterministic for generation, but use a consistent observable color representation that handles the possibility that a rectangle is top-level in one hypothesis and not in another.

Sampled group spacing, base color, split geometry, and deviation flags remain latent even when their distribution parameters depend on observed parent dimensions. This is fine; do not remove them merely to simplify MCMC. Keep them accessible via the trace for future resimulation updates. No custom MH algorithm is required at this stage.

## 6. Output and rendering

The generative model should return a complete tree or equivalent node table containing every rectangle, its attributes, and its actual parent assignment. Derived child lists are optional.

Provide a small utility that exports a flattened observation list:

```text
id, center_x, center_y, length, height, grayscale
```

Include **every non-root node**, including visible parents and containers, not just leaves. The observation list must not contain parent assignments, node depths, leaf/container flags, tree paths, growth order, or sampled latent layout parameters. Keep ground-truth hierarchy and Gestalt metadata separately for later evaluation.

Provide a simple SVG or HTML renderer that renders the generated rectangles in parent-before-child order, using their sampled absolute geometry and grayscale colors. The display should not introduce unmodeled grouping cues such as text labels or colored outlines. If white top-level rectangles on a white canvas have indistinguishable boundaries, make the visibility issue explicit; any visible border or background added to resolve it should also be accounted for in the eventual observed information.

Support generating and saving multiple layouts with reproducible random seeds for debugging and experiments.

## 7. Implementation priorities and validation

Keep the project small and readable. Prefer straightforward Julia functions for deterministic geometry and tree operations, with Gen handling the probabilistic choices. Make tunable values configurable rather than scattering magic numbers throughout the code. Avoid unnecessary dependencies, elaborate UI types, graphics frameworks, and performance optimizations.

Before implementing inference, verify that:

- The model generates diverse layouts with 2–3 top-level nodes, 12–20 total rectangles inclusive, and maximum depth 3.
- All non-root nodes have one valid parent and the tree is acyclic.
- Descendant geometry depends on actual sampled parent geometry.
- Generated layouts exhibit both strong and weak adherence to each intended Gestalt cue.
- All rectangle attributes intended for future conditioning have stable, accessible trace addresses (or a documented exact-observation alternative).
- Rendered rectangles and exported observations agree with the model's actual sampled attributes.
- The flattened observation export includes internal nodes without leaking the original hierarchy.

Include a small runnable example that uses `simulate` to generate a few layouts and saves their rendered images or SVGs, observation lists, and ground-truth trees. Explain the model's actual traced choices, deterministic calculations, and any deviations from this specification.

## 8. Decisions that are not yet fixed

The exact distributions, palette, expansion probability, spacing percentages, margins, size fractions, noise magnitudes, and number of example layouts have not been finalized. Choose simple initial values, expose them as configuration, and document those choices. The intended behavior above is more important than any illustrative numerical value.

Do not implement the inference algorithm or experimental evaluation until the forward model is working and its generated layouts have been inspected.
