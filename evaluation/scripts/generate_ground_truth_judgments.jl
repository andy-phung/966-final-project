using JSON3

const base_dir = abspath(@__DIR__)
const layouts_dir_arg = length(ARGS) >= 1 ? ARGS[1] : joinpath(base_dir, "layouts_to_test_on")
const output_arg = length(ARGS) >= 2 ? ARGS[2] : joinpath(base_dir, "ground_truth_judgments.csv")

layouts_dir = abspath(layouts_dir_arg)
output_path = abspath(output_arg)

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
]

function generate_ground_truth_csv(layout_paths, pair_directory, output_path, header)
    mkpath(dirname(output_path))
    row_count = 0
    open(output_path, "w") do output
        println(output, join(header, ","))

        for layout_path in layout_paths
            tree_name = basename(layout_path)
            stem = splitext(tree_name)[1]
            pair_path = joinpath(pair_directory, "$(stem).pairs.json")
            isfile(pair_path) ||
                error("Missing pair file for $tree_name: $pair_path")

            layout = JSON3.read(read(layout_path, String))
            pair_payload = JSON3.read(read(pair_path, String))
            pairs = pair_payload.pairs
            length(pairs) == 10 ||
                error("Expected exactly 10 pairs in $pair_path")

            parent_by_id = Dict(
                Int(node.id) => Int(node.parent_id)
                for node in layout.nodes
            )

            for (pair_index, pair) in enumerate(pairs)
                id_1 = Int(pair.id_1)
                id_2 = Int(pair.id_2)
                haskey(parent_by_id, id_1) ||
                    error("$tree_name pair references missing node $id_1")
                haskey(parent_by_id, id_2) ||
                    error("$tree_name pair references missing node $id_2")

                parent_1 = parent_by_id[id_1]
                parent_2 = parent_by_id[id_2]
                same_group =
                    parent_1 != 0 && parent_1 == parent_2

                values = [
                    "ground_truth",
                    tree_name,
                    pair_index - 1,
                    id_1,
                    id_2,
                    same_group ? "yes" : "no",
                    0,
                    "",
                    "",
                ]
                println(output, join((csv_escape(value) for value in values), ","))
                row_count += 1
            end
        end
    end
    return row_count
end

row_count = generate_ground_truth_csv(layout_paths, layouts_dir, output_path, header)
println("Wrote $row_count ground-truth judgments to $output_path")
