include("model.jl")
using JSON3
using Random

struct Observation
    id::Int
    center_x::Float64
    center_y::Float64
    length::Float64
    height::Float64
    grayscale::Int
end

Base.@kwdef struct InferenceConfig
    stopping_mode::Symbol = :posterior
    window::Int = 200
    epsilon::Float64 = 0.1
    minimum_iterations::Int = 500
    maximum_iterations::Int = 5000
    posterior_threshold::Float64 = 0.70
    supporting_move_probability::Float64 = 0.20
    seed::Union{Nothing,Int} = nothing
end

struct InferenceResult
    trace
    observations::Vector{Observation}
    parent_ids::Dict{Int,Int}
    returned_tree_score::Float64
    best_score::Float64
    score_history::Vector{Float64}
    iterations::Int
    accepted_moves::Int
    acceptance_rate::Float64
    parent_move_attempts::Int
    parent_move_accepts::Int
    parent_acceptance_rate::Float64
    termination_reason::String
    stopping_mode::Symbol
    distinct_trees::Int
    dominant_frequency::Float64
end

function observations_from_dicts(items)
    observations = Observation[]
    for item in items
        id = Int(item["id"])
        center_x = Float64(get(item, "center_x", get(item, "x", 0.0)))
        center_y = Float64(get(item, "center_y", get(item, "y", 0.0)))
        length = Float64(get(item, "length", get(item, "width", 0.0)))
        height = Float64(get(item, "height", 0.0))
        grayscale = Int(get(item, "grayscale", get(item, "color", 255)))
        push!(observations, Observation(id, center_x, center_y, length, height, grayscale))
    end
    sort!(observations; by=observation -> observation.id)
    return observations
end

function observations_from_json(path::AbstractString)
    layout = JSON3.read(read(path, String))
    return observations_from_dicts(layout.nodes)
end

function validate_observations(observations::Vector{Observation})
    isempty(observations) && error("At least one observation is required")
    for (index, observation) in enumerate(observations)
        observation.id == index || error("Observed IDs must be exactly 1 through $(length(observations))")
        observation.length > 0 && observation.height > 0 ||
            error("Observed dimensions must be positive")
        0 <= observation.grayscale <= 255 ||
            error("Observed grayscale must be between 0 and 255")
    end
    12 <= length(observations) <= 20 ||
        error("This model requires 12 to 20 observations")
end

function observations_from_input(input)
    if input isa Vector{Observation}
        return input
    elseif input isa AbstractVector
        return observations_from_dicts(input)
    elseif input isa AbstractString
        return observations_from_json(input)
    end
    error("Unsupported observation input")
end

function observation_choice_map(observations::Vector{Observation})
    choices = choicemap()
    for observation in observations
        choices[(:center_x, observation.id)] = observation.center_x
        choices[(:center_y, observation.id)] = observation.center_y
        choices[(:log_length, observation.id)] = log(observation.length)
        choices[(:log_height, observation.id)] = log(observation.height)
        choices[(:grayscale, observation.id)] = observation.grayscale + 1
    end
    choices[:valid_tree] = true
    return choices
end

function extract_parent_ids(roots::Vector{UINode}, node_count::Int)
    parent_ids = Dict{Int,Int}()
    function visit(node::UINode)
        parent_ids[node.id] = node.parent_id
        for child in node.children
            visit(child)
        end
    end
    for root in roots
        visit(root)
    end
    for id in 1:node_count
        haskey(parent_ids, id) || error("Missing node $id from inferred trace")
    end
    return parent_ids
end

function validate_parent_tree(parent_ids::Dict{Int,Int}, node_count::Int)
    root_count = 0
    for id in 1:node_count
        haskey(parent_ids, id) || return false
        parent = parent_ids[id]
        parent == id && return false
        if parent == 0
            root_count += 1
        elseif !(1 <= parent <= node_count)
            return false
        end
    end
    2 <= root_count <= 3 || return false

    for id in 1:node_count
        current = id
        depth = 1
        visited = Set{Int}()
        while parent_ids[current] != 0
            current in visited && return false
            push!(visited, current)
            depth += 1
            depth <= 3 || return false
            current = parent_ids[current]
        end
    end
    return true
end

function parent_tree_key(parent_ids::Dict{Int,Int}, node_count::Int)
    return join((parent_ids[id] for id in 1:node_count), ",")
end

function initialize_trace(observations::Vector{Observation}, config::UIConfig)
    choices = observation_choice_map(observations)
    node_count = length(observations)
    trace, = generate(generate_ui, (config, node_count), choices)
    score = get_score(trace)
    isfinite(score) ? (trace, score) : (nothing, -Inf)
end

function infer_ui(
    input;
    config::UIConfig=DEFAULT_UI_CONFIG,
    inference_config::InferenceConfig=InferenceConfig(),
)
    observations = observations_from_input(input)
    validate_observations(observations)
    node_count = length(observations)
    inference_config.stopping_mode in (:posterior, :delta, :fixed) ||
        error("stopping_mode must be :posterior, :delta, or :fixed")

    inference_config.seed !== nothing && Random.seed!(inference_config.seed)

    trace = nothing
    initial_score = -Inf
    for _ in 1:10000
        candidate, score = initialize_trace(observations, config)
        if candidate !== nothing && score > initial_score
            trace = candidate
            initial_score = score
        end
        trace !== nothing && initial_score > -Inf && break
    end
    trace === nothing && error("Could not initialize a finite constrained trace")

    best_trace = trace
    best_score = get_score(trace)
    score_history = Float64[get_score(trace)]
    accepted_moves = 0
    parent_move_attempts = 0
    parent_move_accepts = 0
    tree_counts = Dict{String,Int}()
    modal_tree_key = ""
    modal_tree_trace = trace
    modal_tree_best_score = best_score
    modal_tree_traces = Dict{String,Any}()
    modal_tree_scores = Dict{String,Float64}()
    distinct_tree_count = 0
    all_tree_counts = Dict{String,Int}()

    termination_reason = "maximum_iterations"
    for iteration in 1:inference_config.maximum_iterations
        is_parent_move = false
        if rand() < inference_config.supporting_move_probability
            choices = get_choices(trace)
            addresses = Any[]
            for id in 1:node_count
                for address in (
                    (:spacing, id),
                    (:spacing_small, id),
                    (:gap, id),
                    (:gap_deviation, id),
                    (:base_color, id),
                    (:length_deviation, id),
                    (:height_deviation, id),
                    (:alignment_x_deviation, id),
                    (:alignment_y_deviation, id),
                )
                    has_value(choices, address) && push!(addresses, address)
                end
            end
            for split_index in 1:2
                for address in (
                    (:split_region, split_index),
                    (:split_orientation, split_index),
                    (:split_fraction, split_index),
                )
                    has_value(choices, address) && push!(addresses, address)
                end
            end
            selection = isempty(addresses) ?
                select((:parent, rand(1:node_count))) :
                select(rand(addresses))
        else
            id = rand(1:node_count)
            parent_move_attempts += 1
            is_parent_move = true
            selection = select((:parent, id))
        end

        trace, accepted = mh(trace, selection)
        accepted && (accepted_moves += 1)
        if is_parent_move && accepted
            parent_move_accepts += 1
        end

        roots = get_retval(trace)
        parent_ids = extract_parent_ids(roots, node_count)
        validate_parent_tree(parent_ids, node_count) ||
            error("MH returned an invalid parent tree")
        all_key = parent_tree_key(parent_ids, node_count)
        all_tree_counts[all_key] = get(all_tree_counts, all_key, 0) + 1
        distinct_tree_count = length(all_tree_counts)

        score = get_score(trace)
        if isfinite(score) && score > best_score
            best_score = score
            best_trace = trace
        end
        push!(score_history, best_score)

        if iteration > inference_config.minimum_iterations &&
            inference_config.stopping_mode == :posterior
            key = parent_tree_key(parent_ids, node_count)
            tree_counts[key] = get(tree_counts, key, 0) + 1
            distinct_tree_count = length(tree_counts)
            retained = sum(values(tree_counts))

            if !haskey(modal_tree_traces, key) || score > get(modal_tree_scores, key, -Inf)
                modal_tree_traces[key] = trace
                modal_tree_scores[key] = score
            end

            modal_key = ""
            modal_count = 0
            for (key, frequency) in tree_counts
                if frequency > modal_count
                    modal_key = key
                    modal_count = frequency
                end
            end
            dominant_frequency = modal_count / retained

            if modal_key != ""
                modal_tree_key = modal_key
            end

            if retained >= inference_config.window &&
                dominant_frequency >= inference_config.posterior_threshold
                termination_reason = "dominant_posterior_frequency"
                break
            end
        elseif inference_config.stopping_mode == :delta &&
            iteration >= inference_config.minimum_iterations
            reference = max(1, iteration - inference_config.window)
            reference_score = score_history[reference + 1]
            if best_score - reference_score <= inference_config.epsilon
                termination_reason = "delta_stabilized"
                break
            end
        end
    end

    if inference_config.stopping_mode == :fixed
        termination_reason = "maximum_iterations"
    end

    returned_trace = trace
    returned_parent_ids = extract_parent_ids(get_retval(trace), node_count)
    returned_tree_score = get_score(trace)

    if inference_config.stopping_mode == :posterior && modal_tree_key != "" &&
        haskey(modal_tree_traces, modal_tree_key)
        modal_trace = modal_tree_traces[modal_tree_key]
        modal_roots = get_retval(modal_trace)
        returned_parent_ids = extract_parent_ids(modal_roots, node_count)
        returned_trace = modal_trace
        returned_tree_score = get(modal_tree_scores, modal_tree_key, get_score(modal_trace))
    end

    validate_parent_tree(returned_parent_ids, node_count) ||
        error("Returned an invalid parent tree")

    dominant_frequency = 0.0
    if !isempty(tree_counts)
        dominant_frequency = maximum(values(tree_counts)) / sum(values(tree_counts))
    end

    iterations = length(score_history) - 1
    acceptance_rate = accepted_moves / iterations
    parent_acceptance_rate = parent_move_attempts == 0 ?
        0.0 :
        parent_move_accepts / parent_move_attempts

    return InferenceResult(
        returned_trace,
        observations,
        returned_parent_ids,
        returned_tree_score,
        best_score,
        score_history,
        iterations,
        accepted_moves,
        acceptance_rate,
        parent_move_attempts,
        parent_move_accepts,
        parent_acceptance_rate,
        termination_reason,
        inference_config.stopping_mode,
        distinct_tree_count,
        dominant_frequency,
    )
end

function same_immediate_parent(parent_ids::Dict{Int,Int}, first_id::Int, second_id::Int)
    haskey(parent_ids, first_id) && haskey(parent_ids, second_id) || return false
    parent_ids[first_id] != 0 &&
        parent_ids[first_id] == parent_ids[second_id]
end

function infer_ui_repeated(input; runs=5, inference_config::InferenceConfig=InferenceConfig(), config::UIConfig=DEFAULT_UI_CONFIG)
    results = []
    for run in 1:runs
        seed = inference_config.seed === nothing ? nothing : inference_config.seed + run - 1
        run_config = InferenceConfig(
            stopping_mode=inference_config.stopping_mode,
            window=inference_config.window,
            epsilon=inference_config.epsilon,
            minimum_iterations=inference_config.minimum_iterations,
            maximum_iterations=inference_config.maximum_iterations,
            posterior_threshold=inference_config.posterior_threshold,
            supporting_move_probability=inference_config.supporting_move_probability,
            seed=seed,
        )
        push!(results, infer_ui(input; config=config, inference_config=run_config))
    end
    return results
end
