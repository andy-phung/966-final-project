include("../inference.jl")
using JSON3

const base_dir = abspath(joinpath(@__DIR__))
const layouts_dir_arg = length(ARGS) >= 1 ? ARGS[1] : joinpath(base_dir, "layouts_to_test_on")
const output_arg = length(ARGS) >= 2 ? ARGS[2] : joinpath(base_dir, "inference_judgments.csv")
const budget_arg = length(ARGS) >= 3 ? ARGS[3] : "5000"
const base_seed_arg = length(ARGS) >= 4 ? ARGS[4] : "1234"
# Optional fifth argument: fixed, delta, or posterior.
const stopping_mode = length(ARGS) >= 5 ? Symbol(ARGS[5]) : :fixed

layouts_dir = abspath(layouts_dir_arg)
output_path = abspath(output_arg)
maximum_iterations = parse(Int, budget_arg)
base_seed = parse(Int, base_seed_arg)

maximum_iterations >= 1 || error("Inference budget must be at least 1")
stopping_mode in (:fixed, :delta, :posterior) ||
    error("Stopping mode must be fixed, delta, or posterior")

function csv_escape(value)
    text = string(value)
    if occursin(',', text) || occursin('"', text) || occursin('\n', text)
        return "\"" * replace(text, "\"" => "\"\"") * "\""
    end
    return text
end

function layout_number(filename)
    match_result = match(r"^layout(\d+)\.json$", filename)
    match_result === nothing && return typemax(Int)
    return parse(Int, match_result.captures[1])
end

layout_paths = sort(
    [
        path for path in readdir(layouts_dir; join=true)
        if isfile(path) &&
            endswith(basename(path), ".json") &&
            !endswith(basename(path), ".pairs.json")
    ];
    by=path -> layout_number(basename(path)),
)

isempty(layout_paths) && error("No layout JSON files found in $layouts_dir")

mkpath(dirname(output_path))
header = [
    "participant_id",
    "tree_file",
    "pair_index",
    "id_1",
    "id_2",
    "answer",
    "response_ms",
    "displayed_at",
    "submitted_at",
    "iterations",
]

open(output_path, "w") do output
    println(output, join(header, ","))

    row_count = 0
    for (layout_offset, layout_path) in enumerate(layout_paths)
        tree_name = basename(layout_path)
        stem = splitext(tree_name)[1]
        pair_path = joinpath(layouts_dir, "$(stem).pairs.json")
        isfile(pair_path) ||
            error("Missing pair file for $tree_name: $pair_path")

        pair_payload = JSON3.read(read(pair_path, String))
        pairs = pair_payload.pairs
        isempty(pairs) && error("Pair file has no pairs: $pair_path")
        length(pairs) == 10 ||
            error("Expected exactly 10 pairs in $pair_path")

        seed = base_seed + layout_offset - 1
        started = time_ns()
        result = infer_ui(
            layout_path;
            inference_config=InferenceConfig(
                stopping_mode=stopping_mode,
                minimum_iterations=stopping_mode == :fixed ? maximum_iterations : min(500, maximum_iterations),
                maximum_iterations=maximum_iterations,
                seed=seed,
            ),
        )
        elapsed_ms = round(Int, (time_ns() - started) / 1_000_000)

        inferred_parent_ids = result.parent_ids
        for (pair_index, pair) in enumerate(pairs)
            id_1 = Int(pair.id_1)
            id_2 = Int(pair.id_2)
            same_group = same_immediate_parent(
                inferred_parent_ids,
                id_1,
                id_2,
            )

            values = [
                "model_inference",
                tree_name,
                pair_index - 1,
                id_1,
                id_2,
                same_group ? "yes" : "no",
                0,
                "",
                "",
                result.iterations,
            ]
            println(output, join((csv_escape(value) for value in values), ","))
            row_count += 1
        end

        println(
            "Processed ",
            tree_name,
            ": ",
            length(pairs),
            " judgments",
            "; inferred score=",
            round(result.best_score; digits=3),
            "; MCMC iterations=",
            result.iterations,
            "; termination=",
            result.termination_reason,
        )
    end

    println("Wrote $row_count judgment rows to $output_path")
end
