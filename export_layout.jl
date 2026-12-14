include("model.jl")
using JSON3
using Random

const export_seed = length(ARGS) >= 2 ? parse(Int, ARGS[2]) : nothing
export_seed === nothing || Random.seed!(export_seed)

const output_path = length(ARGS) >= 1 ? ARGS[1] : joinpath("p5", "layout.json")

function json_number(value::AbstractFloat)
    return string(round(value; digits=3))
end

function flatten_nodes!(nodes::Vector{Dict{String,Any}}, node::UINode)
    push!(nodes, Dict(
        "id" => node.id,
        "parent_id" => node.parent_id,
        "center_x" => node.attributes.center_x,
        "center_y" => node.attributes.center_y,
        "length" => node.attributes.length,
        "height" => node.attributes.height,
        "grayscale" => node.attributes.grayscale,
    ))
    for child in node.children
        flatten_nodes!(nodes, child)
    end
end

function generate_valid_export()
    for attempt in 1:10000
        candidate = simulate(generate_ui, (DEFAULT_UI_CONFIG, nothing))
        if candidate[:valid_tree] && isfinite(get_score(candidate))
            return candidate, get_retval(candidate)
        end
    end
    error("Could not generate a valid UI")
end
trace_export, roots_export = generate_valid_export()

nodes = Dict{String,Any}[]
for root in roots_export
    flatten_nodes!(nodes, root)
end

node_strings = String[]
for node in nodes
    push!(node_strings, string(
        "    {",
        "\"id\":", node["id"],
        ",\"parent_id\":", node["parent_id"],
        ",\"center_x\":", json_number(node["center_x"]),
        ",\"center_y\":", json_number(node["center_y"]),
        ",\"length\":", json_number(node["length"]),
        ",\"height\":", json_number(node["height"]),
        ",\"grayscale\":", node["grayscale"],
        "}",
    ))
end
node_json = join(node_strings, ",\n")

json = """
{
  "canvas": {"length": $(DEFAULT_UI_CONFIG.canvas_length), "height": $(DEFAULT_UI_CONFIG.canvas_height)},
  "nodes": [
$node_json
  ]
}
"""

mkpath(dirname(output_path))
write(output_path, json)
println("Wrote layout with $(length(nodes)) nodes to $output_path")
