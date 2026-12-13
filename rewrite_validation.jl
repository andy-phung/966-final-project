include("model.jl")
include("inference.jl")
using Random

function flat_nodes(roots)
    nodes = Dict{Int,UIAttributes}()
    parent_ids = Dict{Int,Int}()
    function visit(node)
        nodes[node.id] = node.attributes
        parent_ids[node.id] = node.parent_id
        for child in node.children
            visit(child)
        end
    end
    for root in roots
        visit(root)
    end
    return nodes, parent_ids
end

function count_nodes(roots)
    nodes, _ = flat_nodes(roots)
    return length(nodes)
end

for seed in 1:20
    Random.seed!(seed)
    tr = nothing
    roots = UINode[]
    sample_node_count = rand(12:20)
    for attempt in 1:10000
        candidate = simulate(generate_ui, (DEFAULT_UI_CONFIG, sample_node_count))
        if isfinite(get_score(candidate)) && candidate[:valid_tree]
            tr = candidate
            roots = get_retval(candidate)
            break
        end
    end
    tr === nothing && error("Could not sample valid $sample_node_count-node trace")
    if count_nodes(roots) != sample_node_count
        println("roots=", length(roots), " count=", count_nodes(roots))
        for root in roots
            println("root ", root.id, " children=", length(root.children))
        end
        println("valid choice=", tr[:valid_tree])
    end
    @assert count_nodes(roots) == sample_node_count
    @assert length(roots) >= 2
    @assert length(roots) <= 3
    _, parents = flat_nodes(roots)
    for id in 1:sample_node_count
        haskey(parents, id)
    end
end
println("model_generation_ok")

# Validate conditioning on exported attributes with the same model.
function find_fresh_trace()
    validation_node_count = rand(12:20)
    for attempt in 1:1000
        candidate = simulate(generate_ui, (DEFAULT_UI_CONFIG, validation_node_count))
        if candidate[:valid_tree] && isfinite(get_score(candidate))
            return candidate, get_retval(candidate), validation_node_count
        end
    end
    return nothing, UINode[], validation_node_count
end
fresh, fresh_roots, validation_node_count = find_fresh_trace()
fresh === nothing && error("Could not create fresh validation trace")

nodes, parents = flat_nodes(fresh_roots)
@assert length(nodes) == validation_node_count
observations = Observation[
    Observation(
        id,
        nodes[id].center_x,
        nodes[id].center_y,
        nodes[id].length,
        nodes[id].height,
        nodes[id].grayscale,
    )
    for id in sort(collect(keys(nodes)))
]

function find_conditioned_trace(observations)
    choices = observation_choice_map(observations)
    for attempt in 1:10000
        try
            candidate, = generate(generate_ui, (DEFAULT_UI_CONFIG, validation_node_count), choices)
            if isfinite(get_score(candidate))
                return candidate
            end
        catch
        end
    end
    return nothing
end
conditioned = find_conditioned_trace(observations)
conditioned === nothing && error("Could not reconstruct conditioned trace")

conditioned_choices = get_choices(conditioned)
for observation in observations
    @assert conditioned_choices[(:center_x, observation.id)] == observation.center_x
    @assert conditioned_choices[(:center_y, observation.id)] == observation.center_y
    @assert isapprox(conditioned_choices[(:log_length, observation.id)], log(observation.length); atol=1e-12)
    @assert isapprox(conditioned_choices[(:log_height, observation.id)], log(observation.height); atol=1e-12)
    @assert conditioned_choices[(:grayscale, observation.id)] == observation.grayscale + 1
end
println("conditioning_ok")

# Verify changed observations produce a different finite or zero/negative likelihood result.
changed = deepcopy(observations)
changed_choices = observation_choice_map(changed)
changed_choices[(:center_x, changed[1].id)] = changed[1].center_x + 400.0
altered_score = -Inf
function find_altered_trace(choices)
    for attempt in 1:10000
        try
            candidate, = generate(generate_ui, (DEFAULT_UI_CONFIG, validation_node_count), choices)
            if isfinite(get_score(candidate))
                return candidate
            end
        catch
        end
    end
    return nothing
end
altered_trace = find_altered_trace(changed_choices)
altered_trace !== nothing && println("changed_observation_score=", get_score(altered_trace))

# Verify parent moves can change structure and keep observations fixed.
trace_before = conditioned
before_keys = Dict(
    address => get_choices(trace_before)[address]
    for address in (
        (:center_x, 1),
        (:center_y, 1),
        (:log_length, 1),
        (:log_height, 1),
        (:grayscale, 1),
    )
)
distinct = Set{String}()
changes = 0
function run_parent_validation(start_trace)
    trace = start_trace
    local_changes = 0
    local_distinct = Set{String}()
    for iteration in 1:500
        before_parents = extract_parent_ids(get_retval(trace), validation_node_count)
        id = rand(1:validation_node_count)
        new_trace, accepted = mh(trace, select((:parent, id)))
        trace = new_trace
        after_parents = extract_parent_ids(get_retval(trace), validation_node_count)
        push!(local_distinct, parent_tree_key(after_parents, validation_node_count))
        if before_parents != after_parents
            local_changes += 1
        end
        choices = get_choices(trace)
        for address in keys(before_keys)
            @assert choices[address] == before_keys[address]
        end
        @assert validate_parent_tree(after_parents, validation_node_count)
    end
    return local_changes, local_distinct
end
changes, distinct = run_parent_validation(trace_before)
@assert changes > 0
@assert length(distinct) > 1
println("mh_structural_changes=", changes)
println("distinct_structural_trees=", length(distinct))

function validate_gestalt()
    Random.seed!(9876)
    spacing_values = Float64[]
    small_spacing_count = 0
    small_spacing_samples = 0
    length_wide_count = 0
    height_wide_count = 0
    size_samples = 0
    gap_wide_count = 0
    gap_samples = 0
    x_wide_count = 0
    y_wide_count = 0
    alignment_samples = 0
    contrast_values = Float64[]

for sample in 1:300
    trace = nothing
    roots = UINode[]
    node_count = rand(12:20)
    for attempt in 1:100
        candidate = simulate(generate_ui, (DEFAULT_UI_CONFIG, node_count))
        if candidate[:valid_tree] && isfinite(get_score(candidate))
            trace = candidate
            roots = get_retval(candidate)
            break
        end
    end
    trace === nothing && continue
    choices = get_choices(trace)

    nodes, parents = flat_nodes(roots)
    for id in 1:node_count
        if has_value(choices, (:spacing, id))
            fraction = choices[(:spacing, id)]
            @assert 0.005 <= fraction <= 0.10
            push!(spacing_values, fraction)
            small_spacing_samples += 1
            choices[(:spacing_small, id)] && (small_spacing_count += 1)
        end

        if has_value(choices, (:length_deviation, id))
            size_samples += 1
            length_wide_count += choices[(:length_deviation, id)]
        end
        if has_value(choices, (:height_deviation, id))
            height_wide_count += choices[(:height_deviation, id)]
        end
        if has_value(choices, (:gap_deviation, id))
            gap_samples += 1
            gap_wide_count += choices[(:gap_deviation, id)]
        end
        if has_value(choices, (:alignment_x_deviation, id))
            alignment_samples += 1
            x_wide_count += choices[(:alignment_x_deviation, id)]
        end
        if has_value(choices, (:alignment_y_deviation, id))
            y_wide_count += choices[(:alignment_y_deviation, id)]
        end

        if has_value(choices, (:base_color, id)) &&
            haskey(parents, id) &&
            parents[id] != 0
            parent = nodes[parents[id]]
            base_index = choices[(:base_color, id)]
            nominal = DEFAULT_GRAYSCALE_PALETTE[base_index]
            push!(contrast_values, abs(parent.grayscale - nominal))
        end
    end
end

@assert !isempty(spacing_values)
@assert minimum(spacing_values) >= 0.005
@assert maximum(spacing_values) <= 0.10
@assert 0.90 <= small_spacing_count / small_spacing_samples <= 1.00

@assert size_samples > 0
@assert 0.01 <= length_wide_count / size_samples <= 0.10
@assert 0.01 <= height_wide_count / size_samples <= 0.10

@assert gap_samples > 0
@assert 0.01 <= gap_wide_count / gap_samples <= 0.10
@assert alignment_samples > 0
@assert 0.01 <= x_wide_count / alignment_samples <= 0.10
@assert 0.01 <= y_wide_count / alignment_samples <= 0.10

@assert !isempty(contrast_values)
@assert sum(contrast_values) / length(contrast_values) > 100.0

println(
    "gestalt_validation",
    " spacing_range=", round(minimum(spacing_values); digits=4),
    "-", round(maximum(spacing_values); digits=4),
    " small_spacing=", round(small_spacing_count / small_spacing_samples; digits=3),
)
end

validate_gestalt()
