# Project specification — MCMC inference

## 1. Objective

Use Gen.jl's built-in Metropolis–Hastings (MH) inference to reconstruct the hierarchy of a generated UI from its visible rectangle attributes. Return a single best-scoring tree and the computational effort required to reach it. Use the probabilistic model already implemented according to `GENERATIVE_MODEL_SPEC.md`; do not introduce MDL, adaptive computation, or a separate inference model.

## 2. Input and inference state

- Input: a flattened list of **all** non-root rectangles, including internal containers: `id, x, y, width, height, color`. The number of rectangles and screen dimensions are known.
- Do not provide the original parent assignments, node depths, generation order, or Gestalt metadata to inference.
- The hypothesis is a tree represented by one parent ID per rectangle. ID 0 denotes the screen root. Node IDs and observed attributes remain fixed throughout inference.
- Additional sampled layout parameters (e.g. shared spacing, nominal color, subdivision parameters) are supporting latent variables, not primary inference outputs.
- Construct a Gen choice map constraining the observed attributes at their existing trace addresses. Initialize with `generate` using the same generative model conditioned on these observations. Start with a valid, finite-score hypothesis, not the ground-truth tree. A depth-1 initialization is acceptable only if supported by the model's prior; otherwise sample a valid initial tree without using ground truth. Any initialization-only constraints must not freeze latent variables during subsequent MH updates.

## 3. MCMC proposals and acceptance/rejection

Use Gen's built-in resimulation MH rather than manually calculating probabilities or implementing a custom MH algorithm.

At each iteration:

1. Select a latent random-choice address (or a block of related addresses) to resample. The main structural move is randomly selecting a rectangle and proposing a different parent. Occasionally resample supporting layout parameters as well.
2. Call `mh(trace, selection)` using the model's actual addresses. Gen generates the proposal, evaluates the prior and observation likelihood, accounts for proposal probabilities, and accepts or rejects the update.
3. Keep the returned trace, including when the proposal is rejected. Never select observed attributes for resampling.
4. Record the trace score via `Gen.get_score(trace)` and retain the highest-scoring trace encountered.

Illustrative update, assuming this address convention matches the model:

```julia
trace, accepted = mh(trace, select((:parent, i)))
```

Parent proposals must preserve the node count, unique identities, acyclicity, and the model's depth/root-count restrictions. Ensure the proposal scheme can explore alternative supported hierarchies, including changes in the number of top-level nodes. Inspect the existing model before choosing selections: a growth prior that only permits earlier IDs as parents may need an explicit latent ordering or a compatible structural proposal. Invalid moves must not crash the model or be silently repaired. If a structural change introduces/removes supporting latent choices, use a Gen-compatible update and verify that all observations remain constrained. Prefer simple valid moves; add joint/block updates only if necessary.

The target is the joint posterior over the tree and supporting layout parameters given the visible rectangles. Short MH runs with best-score tracking approximate joint MAP inference, not exact marginal MAP over trees.

## 4. Stopping condition

Use a **delta-based stopping heuristic on the best log score**, not pairwise grouping probabilities. Define `delta = best_score_now - best_score_W_iterations_ago`.

- Stop if `delta <= epsilon` for a full window of `W` proposal attempts, after a minimum run length, or if the maximum iteration budget is reached.
- Initial configurable values: `W = 200`, `epsilon = 0.1` log-score units, minimum 500 iterations, maximum 5,000 iterations.
- A dominant-tree posterior threshold may also be used: after at least 500 burn-in iterations, estimate the fraction of post-burn-in MCMC samples represented by the most frequent complete parent map. Stop once that fraction reaches 97.5% (configurable), if it is reached, before the maximum budget.
- Count each MH proposal attempt (accepted or rejected) as one computational step. Record the termination reason. Return the best trace, not necessarily the last trace.

This is a practical stability heuristic, not proof of convergence or posterior confidence. Iteration counts are an exploratory proxy for perceptual effort.

## 5. Output and validation

Return/save the inferred parent array (or reconstructed tree with unchanged rectangle attributes), best score, score history, iteration count, acceptance counts/rate, and termination reason. Support reproducible random seeds and independent repeated runs.

Validate on a small, visually obvious generated layout before running larger batches. Check that observations stay fixed, all returned trees are valid, scores are finite, and proposals can actually change the hierarchy. Test several seeds and inspect whether the model recovers plausible groupings. Document limitations and any required changes to the generative model.

For later evaluation, expose the final tree so a separate function can answer whether two rectangles share an immediate non-root parent (provisional definition of same group). Do **not** use pairwise judgments, human data, or ground-truth trees to drive MH or its stopping condition. Do not implement the human experiment or statistical analysis in this stage.

Reference: [Gen.jl — Basics of MCMC and MAP Inference](https://www.gen.dev/docs/stable/tutorials/mcmc_map/).
