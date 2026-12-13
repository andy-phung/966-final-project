include("inference.jl")

const ground_truth_path = length(ARGS) >= 1 ? ARGS[1] : "p5/layout.json"
const svg_output_path = length(ARGS) >= 2 ? ARGS[2] : "p5/inference_comparison.svg"
const run_seed = length(ARGS) >= 3 ? parse(Int, ARGS[3]) : 1234
const stopping_mode = length(ARGS) >= 4 ? Symbol(ARGS[4]) : :posterior
const posterior_threshold = length(ARGS) >= 5 ? parse(Float64, ARGS[5]) : 0.70

function read_layout(path)
    layout = JSON3.read(read(path, String))
    canvas_length = Int(layout.canvas.length)
    canvas_height = Int(layout.canvas.height)
    nodes = [
        Observation(
            Int(node.id),
            Float64(node.center_x),
            Float64(node.center_y),
            Float64(node.length),
            Float64(node.height),
            Int(node.grayscale),
        )
        for node in layout.nodes
    ]
    sort!(nodes; by=node -> node.id)
    return canvas_length, canvas_height, nodes
end

function read_ground_truth(path)
    layout = JSON3.read(read(path, String))
    return Dict(Int(node.id) => Int(node.parent_id) for node in layout.nodes)
end

function structural_edge_comparison(truth::Dict{Int,Int}, predicted::Dict{Int,Int})
    truth_edges = Set((truth[id], id) for id in sort(collect(keys(truth))))
    predicted_edges = Set((predicted[id], id) for id in sort(collect(keys(predicted))))
    shared = length(intersect(truth_edges, predicted_edges))
    mismatched = length(symdiff(truth_edges, predicted_edges))
    edge_f1 = (length(truth_edges) + length(predicted_edges)) == 0 ?
        1.0 :
        2 * shared / (length(truth_edges) + length(predicted_edges))
    return mismatched, edge_f1
end

function same_immediate_parent(parent_ids::Dict{Int,Int}, first_id::Int, second_id::Int)
    haskey(parent_ids, first_id) && haskey(parent_ids, second_id) || return false
    parent_ids[first_id] != 0 &&
        parent_ids[first_id] == parent_ids[second_id]
end

function write_tree_svg(path, truth, predicted, result)
    truth_edges = Set((truth[id], id) for id in sort(collect(keys(truth))))
    predicted_edges = Set((predicted[id], id) for id in sort(collect(keys(predicted))))
    shared_edges = intersect(truth_edges, predicted_edges)

    function tree_layout(parent_ids, panel)
        children = Dict{Int,Vector{Int}}()
        roots = Int[]
        for id in sort(collect(keys(parent_ids)))
            parent = parent_ids[id]
            if parent == 0
                push!(roots, id)
            else
                children[parent] = get(children, parent, Int[])
                push!(children[parent], id)
            end
        end

        positions = Dict{Int,Tuple{Float64,Float64}}()
        slot = 0
        function visit(id, depth)
            if !haskey(children, id) || isempty(children[id])
                slot += 1
                positions[id] = (panel + 70.0 + slot * 42.0, 130.0 + depth * 80.0)
            else
                child_positions = Tuple{Float64,Float64}[]
                for child in children[id]
                    visit(child, depth + 1)
                    push!(child_positions, positions[child])
                end
                positions[id] = (
                    sum(position[1] for position in child_positions) / length(child_positions),
                    130.0 + depth * 80.0,
                )
            end
        end
        for root in roots
            visit(root, 0)
        end
        return positions
    end

    lines = String[
        "<?xml version=\"1.0\" encoding=\"UTF-8\"?>",
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"1490\" height=\"650\" viewBox=\"0 0 1490 650\">",
        "<rect width=\"1490\" height=\"650\" fill=\"#202020\"/>",
        "<text x=\"30\" y=\"36\" fill=\"#ffffff\" font-family=\"sans-serif\" font-size=\"22\">Ground-truth tree</text>",
        "<text x=\"790\" y=\"36\" fill=\"#ffffff\" font-family=\"sans-serif\" font-size=\"22\">Inferred tree</text>",
    ]

    for panel in (30.0, 790.0)
        parent_ids = panel == 30.0 ? truth : predicted
        positions = tree_layout(parent_ids, panel)
        push!(lines, "<rect x=\"$panel\" y=\"90\" width=\"640\" height=\"470\" fill=\"#f7f7f7\" stroke=\"#aaaaaa\"/>")
        for id in sort(collect(keys(parent_ids)))
            parent = parent_ids[id]
            parent == 0 && continue
            edge = (parent, id)
            shared = edge in shared_edges
            px, py = positions[parent]
            cx, cy = positions[id]
            push!(lines,
                "<line x1=\"$px\" y1=\"$py\" x2=\"$cx\" y2=\"$cy\" " *
                "stroke=\"$(shared ? "#2477b5" : "#c62828")\" stroke-width=\"$(shared ? "2" : "3")\"/>",
            )
        end
        for id in sort(collect(keys(parent_ids)))
            px, py = positions[id]
            root = parent_ids[id] == 0
            push!(lines,
                "<circle cx=\"$px\" cy=\"$py\" r=\"15\" fill=\"$(root ? "#222222" : "#ffffff")\" stroke=\"#333333\" stroke-width=\"2\"/>",
                "<text x=\"$px\" y=\"$(py + 4)\" text-anchor=\"middle\" font-family=\"sans-serif\" font-size=\"11\" fill=\"$(root ? "#ffffff" : "#111111")\">$id</text>",
            )
        end
    end

    mismatched, edge_f1 = structural_edge_comparison(truth, predicted)
    summary = "mode=$(result.stopping_mode) seed=$run_seed returned_score=$(round(result.returned_tree_score; digits=3)) " *
        "best_score=$(round(result.best_score; digits=3)) iterations=$(result.iterations) " *
        "acceptance=$(round(result.acceptance_rate * 100; digits=2))% " *
        "termination=$(result.termination_reason) mismatch=$mismatched edge_F1=$(round(edge_f1 * 100; digits=2))%"
    push!(lines, "<text x=\"30\" y=\"620\" fill=\"#cccccc\" font-family=\"sans-serif\" font-size=\"13\">$summary</text>")
    push!(lines, "</svg>")
    mkpath(dirname(path))
    write(path, join(lines, "\n"))
end

canvas_length, canvas_height, observations = read_layout(ground_truth_path)
truth = read_ground_truth(ground_truth_path)

config = UIConfig(
    canvas_length,
    canvas_height,
    DEFAULT_GRAYSCALE_PALETTE,
    DEFAULT_UI_CONFIG.margin_fraction,
    DEFAULT_UI_CONFIG.cross_axis_fraction,
    DEFAULT_UI_CONFIG.narrow_size_noise,
    DEFAULT_UI_CONFIG.wide_size_noise,
    DEFAULT_UI_CONFIG.narrow_position_noise,
    DEFAULT_UI_CONFIG.wide_position_noise,
    DEFAULT_UI_CONFIG.color_deviation_probability,
    DEFAULT_UI_CONFIG.wide_deviation_probability,
    DEFAULT_UI_CONFIG.minimum_spacing_fraction,
    DEFAULT_UI_CONFIG.small_spacing_probability,
    DEFAULT_UI_CONFIG.large_spacing_fraction,
)

stopping_mode in (:posterior, :delta, :fixed) ||
    error("stopping mode must be posterior, delta, or fixed")

inference_config = InferenceConfig(
    stopping_mode=stopping_mode,
    posterior_threshold=posterior_threshold,
    seed=run_seed,
)
result = infer_ui(observations; config=config, inference_config=inference_config)

validate_parent_tree(result.parent_ids, length(observations)) ||
    error("Inference returned an invalid tree")

write_tree_svg(svg_output_path, truth, result.parent_ids, result)
mismatched, edge_f1 = structural_edge_comparison(truth, result.parent_ids)

println("mode=", result.stopping_mode)
println("seed=", run_seed)
println("returned score=", result.returned_tree_score)
println("best score=", result.best_score)
println("iterations=", result.iterations)
println("acceptance=", round(result.acceptance_rate * 100; digits=2), "%")
println("parent acceptance=", round(result.parent_acceptance_rate * 100; digits=2), "%")
println("distinct trees=", result.distinct_trees)
println("dominant frequency=", round(result.dominant_frequency * 100; digits=2), "%")
println("termination=", result.termination_reason)
println("structural mismatch=", mismatched)
println("edge F1=", round(edge_f1 * 100; digits=2), "%")
println("comparison SVG=", svg_output_path)
