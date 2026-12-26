using Quarto

src = joinpath(@__DIR__, "src")
figure = "Figure2_TableAlgebra_speedup.svg"
cp(joinpath(@__DIR__, "..", "paper", "Figures", figure), joinpath(src, figure); force=true)

Quarto.render(src)
