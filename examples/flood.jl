using DataFrames, Dates

# 水文函数尚未从 TableAlgebra 导出，需显式加载。
include(joinpath(@__DIR__, "..", "src", "Hydrology", "Hydrology.jl"))

# 两场间隔数日的洪水；Q_obs 和 Q_sim 均为 m³/s，P 为时段降水量。
time = [DateTime(2024, 1, day, hour) for (day, hour) in
        ((1, 0), (1, 1), (1, 2), (1, 3), (5, 0), (5, 1), (5, 2), (5, 3))]
df = DataFrame(; time,
    Q_obs=[0.0, 120, 140, 0, 0, 150, 180, 0],
    Q_sim=[0.0, 110, 145, 5, 0, 160, 170, 5],
    P=[0.0, 2, 0, 0, 0, 2, 0, 0])

# 识别洪水，并提取每场洪水的原始时序。
data, info_events = flood_divide(df, "example"; extend=1)

# 两个函数也可单独使用：info_events 只需包含事件名称及起止时间。
# 流域面积为 322 km²，示例数据间隔为 1 小时。
result = flood_evaluate(df, info_events; area=322, dt=1)

println("洪水时序：")
show(stdout, MIME"text/plain"(), data)
println("\n\n洪水事件：")
show(stdout, MIME"text/plain"(), info_events)
println("\n\n洪水评估：")
show(stdout, MIME"text/plain"(), result)
println()
