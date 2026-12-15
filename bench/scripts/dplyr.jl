# Keep stdout reserved for the benchmark driver's results.
redirect_stdout(stderr) do
    @time @eval using DataFrames, TableAlgebra
end

numeric_query = """@dplyr d |>
    filter(Q > 15) |>
    group_by(site) |>
    summarise(Q_mean = mean(Q), count = n())"""

key_query = """@dplyr d |>
    group_by(site) |>
    summarise(rows = n(), total = sum(value))"""

include("driver.jl")
