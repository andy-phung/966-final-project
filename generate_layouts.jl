if length(ARGS) < 3
    println(
        "Usage: julia --project=. generate_layouts.jl <count> <start-index> <output-directory> [seed]",
    )
    exit(1)
end

count = parse(Int, ARGS[1])
start_index = parse(Int, ARGS[2])
output_directory = abspath(ARGS[3])
base_seed = length(ARGS) >= 4 ? parse(Int, ARGS[4]) : 1234

count >= 1 || error("count must be at least 1")
start_index >= 0 || error("start-index must be nonnegative")

mkpath(output_directory)

for offset in 0:(count - 1)
    index = start_index + offset
    seed = base_seed + index
    output_path = joinpath(output_directory, "layout$(index).json")
    println("Generating layout$(index).json")
    run(`julia --project=. export_layout.jl $output_path $seed`)
end
