# Rewrite 2 — Simplify visual deviation distributions

Apply this change to the current revised `model.jl`, `inference.jl`, and, only if needed, `evaluate_inference.jl`. Keep the existing model and inference architecture. The goal is to remove unnecessary latent deviation flags while preserving the existing visual behavior as closely as a single normal distribution allows.

## 1. Replace Bernoulli + normal mixtures with single normals

In `model.jl`, both horizontal and vertical child-layout branches currently sample a Bernoulli flag to choose between a narrow and a wide standard deviation, then sample a normal. Replace each of these two-choice mechanisms with a single traced normal distribution:

- Length and height: retain the normal in log space and exponentiate the result so dimensions remain positive.
- Center x and center y: retain the normal centered on the expected position.
- Individual gap/along-axis displacement: retain the zero-mean normal, with standard deviation proportional to the parent's longer dimension.

Preserve the nominal geometry calculations, shared sibling spacing, parent-relative layout, and the existing observation addresses (`:log_length`, `:log_height`, `:center_x`, `:center_y`, and `:gap`, each paired with the node ID). The gap remains a supporting latent variable, not an observation.

For example:

```julia
actual_x = @trace(normal(nominal_x, config.position_noise), (:center_x, child.id))
actual_length = exp(@trace(normal(log(nominal_length), config.size_noise), (:log_length, child.id)))
```

Remove the Bernoulli choices at `(:length_deviation, id)`, `(:height_deviation, id)`, `(:alignment_x_deviation, id)`, `(:alignment_y_deviation, id)`, and `(:gap_deviation, id)` entirely. Do not replace them with untraced random choices or manually computed likelihoods.

## 2. Calibrate the new standard deviations

The old default mixture samples the narrow normal 95% of the time and the wide normal 5% of the time. This does NOT mean that exactly 5% of samples are large deviations.

Use the following defaults, calibrated to preserve approximately the old mixture's central 95% interval for each individual deviation (equivalently, its probability of exceeding the corresponding absolute-deviation threshold):

| Deviation | Old narrow / wide sigma | New sigma | Approx. old and new 95% interval around the mean |
|---|---|---|---|
| Position | 3 / 12 px | 3.49 px | +/- 6.84 px |
| Log length or log height | 0.04 / 0.20 | 0.0479 | +/- 0.0938 in log space |
| Gap displacement | 0.015 / 0.08 times parent along-axis dimension | 0.0181 times that dimension | +/- 0.0355 times that dimension |

These values are derived by finding the positive threshold t such that `0.95 * P(abs(X_narrow) > t) + 0.05 * P(abs(X_wide) > t) = 0.05`, then setting the new sigma to `t / 1.959964`. Use the rounded constants above; there is no need to add a calibration function or dependency.

A single normal cannot exactly reproduce a two-normal mixture. In particular, it will generate fewer very extreme outliers. This approximation is intentional: preserve the low/high deviation split at the chosen threshold while simplifying inference. Do not inflate the new sigma to the old wide sigma or set it to the arithmetic average of the two sigmas.

## 3. Clean up configuration and inference

- Replace the narrow/wide size and position configuration fields with `size_noise` and `position_noise`; add `gap_noise_fraction` for the parent-relative gap sigma. Remove `wide_deviation_probability` if no longer used. Update the default configuration and all `UIConfig` constructors/call sites, including the evaluation script.
- Remove references to the deleted deviation addresses from the MCMC supporting-variable selection in `inference.jl` (and any obsolete bookkeeping elsewhere). Keep `(:gap, id)` eligible for resampling.
- Remove redundant code and comments associated with the old mixtures. Avoid adding new abstractions unless needed to prevent duplication or errors.
- Keep both existing stopping modes (`:posterior` and `:delta`) and the optional `:fixed` mode. Do not change thresholds, iteration budgets, tree-frequency counting, scoring, or proposal logic except for removing obsolete addresses.

## 4. Preserve everything else

- Keep the current node-count and hierarchy prior, screen subdivision, top-level rectangle distributions, depth constraints, nominal child dimensions and layout, and stable addresses.
- Keep the shared sibling-spacing distribution (`:spacing_small` and `:spacing`) unchanged: it is a separate bounded, positive spacing parameter, not one of the Gaussian deviations being simplified here.
- Keep color contrast, the shared base color, grayscale categorical sampling, and color deviation probability unchanged.
- Keep forward generation and inference using the same generative function; observations must still be constrained through the Gen choice map, never through a separate observation-dependent likelihood.
- Preserve existing input/output interfaces, JSON format, and evaluation/visualization behavior.

## 5. Validate

1. Generate several UIs and confirm dimensions remain positive, node attributes and tree structure retain their previous format, and the visual variation is comparable to before.
2. Confirm all five deleted Bernoulli address types are absent from traces and proposal selections.
3. Run inference on a generated layout and verify a finite score, unchanged observed attributes, valid inferred hierarchy, and working posterior and delta stopping modes.
4. Check that plausible alternative trees can still be distinguished by the visual likelihood. Do not claim the new approximation guarantees better inference accuracy or mixing.

Report the changes and any tests that could not be run. Keep unrelated fixes or redesigns separate from this rewrite.
