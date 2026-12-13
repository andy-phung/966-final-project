include("model.jl")

for node_count in 12:20
    valid_count = 0
    for attempt in 1:10000
        trace = simulate(generate_ui, (DEFAULT_UI_CONFIG, node_count))
        if trace[:valid_tree]
            valid_count += 1
        end
    end
    println(node_count, " valid=", valid_count)
end
