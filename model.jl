using Gen

const DEFAULT_CANVAS_LENGTH = 1920
const DEFAULT_CANVAS_HEIGHT = 1080
const DEFAULT_GRAYSCALE_PALETTE = (0, 64, 128, 192, 255)

struct UIConfig
    canvas_length::Int
    canvas_height::Int
    palette::NTuple{5,Int}
    margin_fraction::Float64
    cross_axis_fraction::Float64
    narrow_size_noise::Float64
    wide_size_noise::Float64
    narrow_position_noise::Float64
    wide_position_noise::Float64
    color_deviation_probability::Float64
    wide_deviation_probability::Float64
    minimum_spacing_fraction::Float64
    small_spacing_probability::Float64
    large_spacing_fraction::Float64
end

const DEFAULT_UI_CONFIG = UIConfig(
    DEFAULT_CANVAS_LENGTH,
    DEFAULT_CANVAS_HEIGHT,
    DEFAULT_GRAYSCALE_PALETTE,
    0.05,
    0.75,
    0.04,
    0.20,
    3.0,
    12.0,
    0.05,
    0.05,
    0.005,
    0.95,
    0.10,
)

struct UIAttributes
    center_x::Float64
    center_y::Float64
    length::Float64
    height::Float64
    grayscale::Int
end

mutable struct UINode
    id::Int
    parent_id::Int
    attributes::UIAttributes
    children::Vector{UINode}
end

struct Region
    x::Float64
    y::Float64
    length::Float64
    height::Float64
end

function split_region(region::Region, orientation::Int, fraction::Float64)
    if orientation == 1
        first_length = region.length * fraction
        return (
            Region(region.x, region.y, first_length, region.height),
            Region(region.x + first_length, region.y, region.length - first_length, region.height),
        )
    end
    first_height = region.height * fraction
    return (
        Region(region.x, region.y, region.length, first_height),
        Region(region.x, region.y + first_height, region.length, region.height - first_height),
    )
end

function contrast_weights(parent_grayscale::Int, palette::NTuple{5,Int})
    weights = [
        1.0 + 6.0 * abs(palette_value - parent_grayscale) / 255.0
        for palette_value in palette
    ]
    return weights ./ sum(weights)
end

function tree_is_valid(parent_ids::Dict{Int,Int}, node_count::Int)
    root_count = 0
    for id in 1:node_count
        parent_id = get(parent_ids, id, -1)
        parent_id == id && return false
        parent_id == 0 && (root_count += 1)
        parent_id != 0 && !(1 <= parent_id <= node_count) && return false
    end
    2 <= root_count <= 3 || return false

    for id in 1:node_count
        depth = 1
        current = id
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

@gen function generate_ui(config::UIConfig=DEFAULT_UI_CONFIG, node_count=nothing)
    if node_count === nothing
        N = @trace(uniform_discrete(12, 20), :N)
    else
        N = Int(node_count)
    end

    N_top = @trace(uniform_discrete(2, 3), :N_top)

    order_keys = Dict{Int,Float64}()
    for id in 1:N
        order_keys[id] = @trace(normal(0.0, 1.0), (:order_key, id))
    end
    order = sort(collect(1:N); by=id -> order_keys[id])
    root_ids = Set(order[1:N_top])

    parent_ids = Dict{Int,Int}()
    depths = Dict{Int,Int}()
    processed = Int[]
    for id in order
        if id in root_ids
            weights = zeros(Float64, N + 1)
            weights[1] = 1.0
            parent_index = @trace(categorical(weights), (:parent, id))
            parent_ids[id] = 0
            depths[id] = 1
            push!(processed, id)
        else
            eligible = [
                candidate for candidate in processed
                if get(depths, candidate, 1) < 3
            ]
            if isempty(eligible)
                weights = zeros(Float64, N + 1)
                weights[1] = 1.0
                parent_index = @trace(categorical(weights), (:parent, id))
                parent_ids[id] = 0
                continue
            end
            weights = zeros(Float64, N + 1)
            for candidate in eligible
                weights[candidate + 1] = 1.0 / length(eligible)
            end
            parent_index = @trace(
                categorical(weights),
                (:parent, id),
            )
            parent_ids[id] = parent_index - 1
            depths[id] = depths[parent_ids[id]] + 1
            push!(processed, id)
        end
    end

    valid = tree_is_valid(parent_ids, N)
    @trace(bernoulli(valid ? 1.0 : 0.0), :valid_tree)

    if valid
        roots = UINode[]
        all_nodes = Dict{Int,UINode}()
        depths = Dict{Int,Int}()

        for id in 1:N
            all_nodes[id] = UINode(
                id,
                parent_ids[id],
                UIAttributes(960.0, 540.0, 1.0, 1.0, 255),
                UINode[],
            )
        end
        for id in 1:N
            depth = 1
            current = id
            while parent_ids[current] != 0
                depth += 1
                current = parent_ids[current]
            end
            depths[id] = depth
        end

        for id in 1:N
            if parent_ids[id] == 0
                push!(roots, all_nodes[id])
            else
                parent = all_nodes[parent_ids[id]]
                node = all_nodes[id]
                push!(parent.children, node)
            end
        end
        sort!(roots; by=root -> root.id)

        regions = [Region(0.0, 0.0, Float64(config.canvas_length), Float64(config.canvas_height))]
        for split_index in 1:2
            if split_index < length(roots)
                region_index = @trace(
                    categorical(fill(1.0 / length(regions), length(regions))),
                    (:split_region, split_index),
                )
                orientation = @trace(categorical([0.5, 0.5]), (:split_orientation, split_index))
                fraction = @trace(uniform(0.30, 0.70), (:split_fraction, split_index))
                first, second = split_region(regions[region_index], orientation, fraction)
                regions[region_index] = first
                insert!(regions, region_index + 1, second)
            else
                @trace(categorical([1.0]), (:split_region, split_index))
                @trace(categorical([0.5, 0.5]), (:split_orientation, split_index))
                @trace(uniform(0.30, 0.70), (:split_fraction, split_index))
            end
        end

        for (index, root) in enumerate(roots)
            region = regions[index]
            nominal_x = region.x + region.length / 2
            nominal_y = region.y + region.height / 2
            center_x = @trace(normal(nominal_x, 6.0), (:center_x, root.id))
            center_y = @trace(normal(nominal_y, 6.0), (:center_y, root.id))
            log_length = @trace(normal(log(region.length), 0.08), (:log_length, root.id))
            log_height = @trace(normal(log(region.height), 0.08), (:log_height, root.id))
            grayscale_weights = zeros(Float64, 256)
            grayscale_weights[256] = 1.0
            grayscale_index = @trace(categorical(grayscale_weights), (:grayscale, root.id))
            root.attributes = UIAttributes(
                center_x,
                center_y,
                exp(log_length),
                exp(log_height),
                grayscale_index - 1,
            )
        end

        for depth in 1:2
            for parent in sort(collect(values(all_nodes)); by=node -> node.id)
                depths[parent.id] == depth || continue
                children = parent.children
                isempty(children) && continue

                small_spacing = @trace(
                    bernoulli(config.small_spacing_probability),
                    (:spacing_small, parent.id),
                )
                spacing_fraction = small_spacing ?
                    @trace(
                        uniform(
                            config.minimum_spacing_fraction,
                            (config.minimum_spacing_fraction + config.large_spacing_fraction) / 2,
                        ),
                        (:spacing, parent.id),
                    ) :
                    @trace(
                        uniform(
                            (config.minimum_spacing_fraction + config.large_spacing_fraction) / 2,
                            config.large_spacing_fraction,
                        ),
                        (:spacing, parent.id),
                    )
                spacing = max(parent.attributes.length, parent.attributes.height) * spacing_fraction

                base_index = @trace(
                    categorical(contrast_weights(parent.attributes.grayscale, config.palette)),
                    (:base_color, parent.id),
                )
                nominal_grayscale = config.palette[base_index]

                horizontal = parent.attributes.length >= parent.attributes.height
                k = length(children)
                sort!(children; by=child -> child.id)

                if horizontal
                    available = parent.attributes.length -
                        2 * parent.attributes.length * config.margin_fraction -
                        spacing * (k - 1)
                    nominal_length = max(1.0, available / k)
                    nominal_height = parent.attributes.height * config.cross_axis_fraction
                    start_x = parent.attributes.center_x -
                        parent.attributes.length / 2 +
                        parent.attributes.length * config.margin_fraction
                    nominal_y = parent.attributes.center_y

                    for (index, child) in enumerate(children)
                        base_nominal_x = start_x +
                            nominal_length * (index - 0.5) +
                            spacing * (index - 1)
                        wide_gap = @trace(
                            bernoulli(config.wide_deviation_probability),
                            (:gap_deviation, child.id),
                        )
                        gap_sigma = wide_gap ?
                            0.08 * parent.attributes.length :
                            0.015 * parent.attributes.length
                        nominal_x = base_nominal_x + @trace(
                            normal(0.0, gap_sigma),
                            (:gap, child.id),
                        )

                        wide_length = @trace(
                            bernoulli(config.wide_deviation_probability),
                            (:length_deviation, child.id),
                        )
                        length_noise = wide_length ?
                            config.wide_size_noise :
                            config.narrow_size_noise
                        actual_length = exp(@trace(
                            normal(log(nominal_length), length_noise),
                            (:log_length, child.id),
                        ))

                        wide_height = @trace(
                            bernoulli(config.wide_deviation_probability),
                            (:height_deviation, child.id),
                        )
                        height_noise = wide_height ?
                            config.wide_size_noise :
                            config.narrow_size_noise
                        actual_height = exp(@trace(
                            normal(log(nominal_height), height_noise),
                            (:log_height, child.id),
                        ))

                        wide_x = @trace(
                            bernoulli(config.wide_deviation_probability),
                            (:alignment_x_deviation, child.id),
                        )
                        x_noise = wide_x ?
                            config.wide_position_noise :
                            config.narrow_position_noise
                        actual_x = @trace(normal(nominal_x, x_noise), (:center_x, child.id))

                        wide_y = @trace(
                            bernoulli(config.wide_deviation_probability),
                            (:alignment_y_deviation, child.id),
                        )
                        y_noise = wide_y ?
                            config.wide_position_noise :
                            config.narrow_position_noise
                        actual_y = @trace(normal(nominal_y, y_noise), (:center_y, child.id))
                        grayscale_weights = zeros(Float64, 256)
                        grayscale_weights[nominal_grayscale + 1] =
                            1.0 - config.color_deviation_probability
                        grayscale_weights .= grayscale_weights .+
                            config.color_deviation_probability / 256.0
                        grayscale_index = @trace(categorical(grayscale_weights), (:grayscale, child.id))
                        child.attributes = UIAttributes(
                            actual_x,
                            actual_y,
                            actual_length,
                            actual_height,
                            grayscale_index - 1,
                        )
                    end
                else
                    available = parent.attributes.height -
                        2 * parent.attributes.height * config.margin_fraction -
                        spacing * (k - 1)
                    nominal_height = max(1.0, available / k)
                    nominal_length = parent.attributes.length * config.cross_axis_fraction
                    start_y = parent.attributes.center_y -
                        parent.attributes.height / 2 +
                        parent.attributes.height * config.margin_fraction
                    nominal_x = parent.attributes.center_x

                    for (index, child) in enumerate(children)
                        base_nominal_y = start_y +
                            nominal_height * (index - 0.5) +
                            spacing * (index - 1)
                        wide_gap = @trace(
                            bernoulli(config.wide_deviation_probability),
                            (:gap_deviation, child.id),
                        )
                        gap_sigma = wide_gap ?
                            0.08 * parent.attributes.height :
                            0.015 * parent.attributes.height
                        nominal_y = base_nominal_y + @trace(
                            normal(0.0, gap_sigma),
                            (:gap, child.id),
                        )

                        wide_length = @trace(
                            bernoulli(config.wide_deviation_probability),
                            (:length_deviation, child.id),
                        )
                        length_noise = wide_length ?
                            config.wide_size_noise :
                            config.narrow_size_noise
                        actual_length = exp(@trace(
                            normal(log(nominal_length), length_noise),
                            (:log_length, child.id),
                        ))

                        wide_height = @trace(
                            bernoulli(config.wide_deviation_probability),
                            (:height_deviation, child.id),
                        )
                        height_noise = wide_height ?
                            config.wide_size_noise :
                            config.narrow_size_noise
                        actual_height = exp(@trace(
                            normal(log(nominal_height), height_noise),
                            (:log_height, child.id),
                        ))

                        wide_x = @trace(
                            bernoulli(config.wide_deviation_probability),
                            (:alignment_x_deviation, child.id),
                        )
                        x_noise = wide_x ?
                            config.wide_position_noise :
                            config.narrow_position_noise
                        actual_x = @trace(normal(nominal_x, x_noise), (:center_x, child.id))

                        wide_y = @trace(
                            bernoulli(config.wide_deviation_probability),
                            (:alignment_y_deviation, child.id),
                        )
                        y_noise = wide_y ?
                            config.wide_position_noise :
                            config.narrow_position_noise
                        actual_y = @trace(normal(nominal_y, y_noise), (:center_y, child.id))
                        grayscale_weights = zeros(Float64, 256)
                        grayscale_weights[nominal_grayscale + 1] =
                            1.0 - config.color_deviation_probability
                        grayscale_weights .= grayscale_weights .+
                            config.color_deviation_probability / 256.0
                        grayscale_index = @trace(categorical(grayscale_weights), (:grayscale, child.id))
                        child.attributes = UIAttributes(
                            actual_x,
                            actual_y,
                            actual_length,
                            actual_height,
                            grayscale_index - 1,
                        )
                    end
                end
            end
        end
        return roots
    end

    for id in 1:N
        @trace(normal(960.0, 10.0), (:center_x, id))
        @trace(normal(540.0, 10.0), (:center_y, id))
        @trace(normal(log(100.0), 0.10), (:log_length, id))
        @trace(normal(log(100.0), 0.10), (:log_height, id))
        grayscale_weights = zeros(Float64, 256)
        grayscale_weights[256] = 1.0
        @trace(categorical(grayscale_weights), (:grayscale, id))
    end
    for split_index in 1:2
        @trace(categorical([1.0]), (:split_region, split_index))
        @trace(categorical([0.5, 0.5]), (:split_orientation, split_index))
        @trace(uniform(0.30, 0.70), (:split_fraction, split_index))
    end
    return UINode[]
end

const gen_model = generate_ui
