# Rewrite specification — UI generation and inference

Rewrite `model.jl`, `inference.jl`, and `evaluate_inference.jl` to fix the probabilistic model and simplify the implementation. Read the existing files, `GENERATIVE_MODEL_SPEC.md`, and `INFERENCE_SPEC.md` first. This specification supersedes conflicting instructions in those files. Preserve the project's existing scope and rendering/export interface wherever possible. Do not add MDL, adaptive computation, pairwise posterior estimation, or human experiments.

## 1. Correct the central bug in `model.jl`

**Forward generation and inference must use the same probabilistic model.** Inference must condition its random choices, not redefine their distributions to fit the observations.

- Delete the `fixed_observations` argument and every branch depending on it. In particular, delete the narrow `uniform(observed - 1e-6, observed + 1e-6)` distributions (currently around lines 146–168 and 267–295).
- Remove the empty-children shortcut around lines 299–306. Always execute the descendant geometry, spacing, similarity, alignment, and color calculations, including during inference.
- Keep the model's original sequence: sample the complete hierarchy; partition the screen for top-level rectangles; traverse the tree from parents to children; calculate nominal attributes; trace actual attributes around their nominal values. Use actual sampled parent attributes when calculating children's distributions.
- Preserve the 16:9 canvas, current small node-count range (7–10), 2–3 top-level containers, maximum depth 3, grayscale palette, and configurable Gestalt randomization. Retain the one-dimensional child arrangement along the parent's longer axis. All non-root rectangles, including containers, are visible.
- Trace the final observable attributes at stable addresses keyed by rectangle ID, not by parent or traversal path. Shared spacing, subdivision choices, color and deviation parameters may remain supporting latent variables. Do not use untraced randomness inside the model.

Example (illustrative addresses):

```julia
expected_x = ... # depends on the hypothesized tree and layout parameters
x = @trace(normal(expected_x, sigma_x), (:center_x, id))
```

Do not center this distribution on the observed x. Gen will constrain x externally and score its density under the proposed hierarchy.

### Avoid brittle likelihoods

The current very narrow, bounded uniform geometry distributions can give almost every alternative tree zero likelihood, making initialization and MH impractical. Prefer normals with nonzero narrow/wide noise scales for positions and positive-valued distributions for dimensions (e.g. trace log-length and log-height with normal distributions, exponentiate for rendering, and constrain the logarithms during inference). Keep the existing nominal geometry and relative narrow/wide deviation logic. Apply the same distributions in both generation and inference. Do not clamp a traced value after sampling and then treat the clamped value as the observation. Preserve white top-level containers and contrast-biased sibling colors; a categorical mixture of the nominal color and palette-wide deviations can replace redundant color-deviation branches. Document any distribution changes.

## 2. Make the structural prior compatible with inference

Condition on the observed node count N as a model argument. Sample N externally for forward generation. Use explicit traced parent assignments and stable IDs 1:N; 0 denotes the screen. Parent choices must have the same meaning in every execution (e.g. categorical index `parent_id + 1`), not indices into a changing eligible-parent list.

Use one structural prior for both generation and inference. The actual number of top-level containers is latent/derived from the proposed parent map, not supplied from the ground truth or permanently fixed during initialization. Enforce exactly one parent per node, no cycles/self-parenting, 2–3 roots and maximum depth 3. Do not use original generation order to rule out candidate parents.

A simple implementation, if the existing growth prior cannot support these requirements:

- Sample a parent ID for each node from a fixed categorical distribution over the root and other node IDs (zero mass on itself). Give the root a configurable prior weight, e.g. 0.25, and distribute the remaining mass uniformly over other IDs.
- Condition on a traced validity flag (e.g. `@trace(bernoulli(valid_tree ? 1.0 : 0.0), :valid_tree)`, constrained to `true`). Forward generation should also condition on validity, retrying structural samples as necessary. Invalid candidate maps must have zero probability; do not silently repair them. If an invalid execution needs a safe branch to avoid a cyclic traversal, keep every observed address present with a finite placeholder distribution, and ensure the validity constraint makes the entire trace score `-Inf`. Never return such a tree as a result.
- Derive the roots, depth and child lists from the parent map. Use one source of truth for the hierarchy. Use a consistent sibling/region ordering rule; preferably trace ordering keys if needed, rather than revealing the original tree's order through IDs.

This fallback revises the original sequential growth prior, so document the change and use it for forward generation too. Do not introduce a separate inference-only prior. Keep supporting choice addresses stable where practical (e.g. allocate the maximum number of split choices and only use the needed ones). Avoid branch-dependent disappearance of observed choices.

## 3. Correct `inference.jl`

### Condition and initialize

Input is only N, screen dimensions and a flattened list of `id, center_x, center_y, length, height, grayscale` for **every** rectangle. No true parent assignments, depths, spacing, ordering or Gestalt metadata.

Use `observation_choice_map` (currently unused) to constrain the visible choices at their actual trace addresses, plus any required structural validity constraint. Convert exported grayscale to the model's categorical index consistently (`grayscale + 1` if retaining the existing 256-category convention); apply any dimension transformations used in section 1.

```julia
constraints = observation_choice_map(observations)
# Add initialization-only latent constraints to a separate combined map.
trace, _ = generate(generate_ui, (config, N), initial_constraints)
```

Here `initial_constraints` contains the observation constraints plus optional starting latent choices. Adapt the signature to the rewritten model. Never pass an observed-rectangle dictionary into the model to redefine its likelihood. Keep the observation-only choice map separately for validation.

Initialize a valid, finite-score hypothesis using geometry (smallest containing rectangle / nearest plausible parent) or prior sampling. Initialize supporting parameters sensibly if necessary. Do not initialize from the true tree or treat a nonfinite trace as valid. Use bounded retries and informative errors. Initialization-only latent constraints must not prevent later MH updates. Root count must remain inferable.

### MH updates

Use Gen's built-in `mh(trace, selection)`; do not manually implement MH acceptance or probability scoring.

- Primarily select `(:parent, id)` for a random node. Occasionally resample supporting latent choices (spacing, split parameters, ordering keys, base color, deviation flags, etc.). Include some joint structural/supporting moves if single-parent moves mix poorly.
- Choose update blocks with fixed, state-independent probabilities/addresses where possible. Do not bias selection using the current hierarchy without accounting for the proposal probabilities. Never select observed choices or the validity constraint.
- Use returned traces after accepted/rejected proposals. Count every attempted MH move as one iteration. Check that all observations remain fixed, using Gen's MH observation checks or explicit assertions. Log exceptions; remove blanket `catch` blocks that silently hide bugs. Invalid hypotheses should be rejected by the model, not by swallowing arbitrary errors.
- Track `get_score(trace)` and the best finite-scoring trace encountered. This is the **joint log probability/density of tree, supporting latent parameters and observations**, not normalized posterior probability of a tree. Keep it in log space.
- Log parent-move attempts, actual parent changes, acceptance rates by move type, distinct sampled trees, and best-score history. Preserve seed control and repeated independent runs.

## 4. Two selectable stopping criteria

Keep both criteria, selected by one explicit configuration option (`stopping_mode = :posterior` or `:delta`). **Do not stop on whichever criterion happens first.** The maximum iteration budget applies to both. Suggested defaults below are configurable heuristics, not theoretical constants.

### `:posterior` — dominant tree frequency (default)

- Burn-in: 500 attempts; collect at least 200 subsequent samples.
- After burn-in, count the complete ordered parent-ID vector at every iteration, including repeated states after rejections. Ignore supporting latent values when defining tree identity.
- Estimate the dominant tree's posterior mass as its count divided by all retained samples.
- Stop when the dominant tree accounts for at least 0.70 of retained samples, or the maximum budget is reached. Return that **modal tree**, not an unrelated highest-scoring trace. If returning a trace, retain a representative/best-scoring trace for that tree.
- Record the returned tree's estimated mass, number of retained samples and termination reason. Label this as a sample-frequency estimate, not an exact probability or verified confidence. Poor mixing can produce falsely high estimates.

### `:delta` — best joint log score stabilizes

- Record the best score seen so far after every attempted move, with the initial score at iteration 0.
- After at least 500 attempts, compare the current best score with the best score 200 attempts earlier: `delta = best_score_now - best_score_W_ago`.
- Stop if delta <= 0.1, or the maximum budget is reached. Return the best-scoring trace's tree. This approximates joint MAP, not marginal tree MAP.
- This is a stability heuristic, not evidence of posterior confidence.

Both modes: initial maximum 5,000 attempts. Report `maximum_iterations` if capped rather than claiming convergence. Record the global best score separately from the returned tree's score when different. Preserve an optional fixed-budget diagnostic run (no early stopping).

## 5. Clean up `evaluate_inference.jl` and unused code

- Preserve the existing single-layout runner and side-by-side tree SVG. Read the layout once, retain its true parent map only for evaluation, and pass only visible observations to `infer_ui`. Use the layout's actual canvas dimensions in the model config.
- Expose the stopping mode and threshold through configuration/CLI and print the mode, seed, termination reason, iteration count, returned-tree score, best score, acceptance statistics and dominant frequency where applicable.
- Keep structural edge comparison. Label edge F1 accurately (with one parent edge per node it equals parent-assignment accuracy); the symmetric-difference edge count is twice the number of wrong parent assignments. Keep the simple same-immediate-non-root-parent function for later evaluation. Do not build the final behavioral experiment now.
- Delete all dead inference-only likelihood branches, duplicate nested conditions, unused functions/imports/aliases, and obsolete configuration paths after checking callers (including the external generator/exporter). Consolidate duplicated geometry code for horizontal/vertical arrangements where this improves readability. Use a proper JSON parser instead of fragile regex parsing, and share the layout-loading logic. Keep CSV support only if it is used. Do not introduce unnecessary modules, abstractions or dependencies.
- Preserve the JSON/SVG export contract used by existing rendering tools; update external callers if necessary. Regenerate test layouts after changing the model; do not use old layouts as exact in-model validation fixtures.

## 6. Validate before declaring the rewrite complete

1. Generate a fresh small UI. Preserve its generating trace for **debugging only**. Condition the same model on the exported observations and verify exact attribute/ID agreement (allow roundoff for reversible transforms).
2. Verify the original trace has finite score, and reconstruct/score a complete choice map under the same model. Compare a sensible candidate hierarchy and a deliberately bad one using appropriately assigned supporting parameters. Visual likelihood must actually change with hierarchy; report scores. Changing observed geometry should also affect scores. Do not require the true tree to always have the highest joint score.
3. Verify valid parent-changing proposals occur, invalid trees cannot be accepted, observed values never change, and supporting parameters are genuinely present and resampled.
4. Run several seeds on the same obvious layout with early stopping disabled. Report distinct trees, structural changes, acceptance rates, scores and reconstruction accuracy. If chains are stuck, improve initialization, likelihood support or valid block proposals, rather than removing likelihoods or loosening the confidence criterion to conceal the problem.
5. Test both stopping modes separately, including a maximum-budget run. Verify that the returned tree corresponds to the selected criterion. Report any remaining limitations honestly.

Keep the final implementation small, readable and faithful to these instructions. Report the files changed, the tests actually run, any deliberate changes to the prior/likelihood, and how to run each stopping mode. Do not claim that the model works without validation.

References: [Gen MCMC/MAP tutorial](https://www.gen.dev/docs/stable/tutorials/mcmc_map/), [Generative Function Interface](https://www.gen.dev/docs/stable/ref/core/gfi/), [Choice Maps](https://www.gen.dev/docs/stable/ref/core/choice_maps/).
