# From the repository root: julia --project=bench -i bench/scripts/flood_evaluation_steps.jl
using Dates: Day

include("../../src/Hydrology/Hydrology.jl")

time = Date(2024, 1, 1):Day(1):Date(2024, 1, 6)
Q_obs = [1.0, 10.0, 3.0, 2.0, 8.0, 4.0]
Q_sim = [2.0, 7.0, 11.0, 1.0, 9.0, 3.0]
info_flood = DataFrame(group_name=["A", "empty", "B"],
    date_beg=[time[1], time[end] + Day(1), time[4]],
    date_end=[time[3], time[end] + Day(2), time[6]])
area = 86.4
at_obs_peak = false

df = DataFrame(; time, Q_obs, Q_sim)
windows = @dplyr info_flood |> mutate(group = row_number())
data = FilterData_events(df, windows)

score(obs, sim) = _flood_evaluate(obs, sim; area, at_obs_peak)
events = @dplyr data |>
    group_by(group, group_name) |>
    summarise(scores=score(Q_obs, Q_sim)) |>
    mutate(group=row_number())

first_event_long = first(events.scores)
event = @dplyr events |> unnest(scores)
event_summary = map((Qmax=:Qmax, Qtime=:Qtime, R=:R)) do metric
    rows = @dplyr event |> filter(type == !!metric)
    GOF(rows.obs, rows.sim)
end
result = (; event, event_summary, all=GOF(Q_obs, Q_sim))

function show_step(name, value)
    println("\n--- ", name, " ---")
    show(stdout, MIME"text/plain"(), value)
    println()
end

show_step("df", df)
show_step("windows", windows)
show_step("data", data)
show_step("events", events)
show_step("first_event_long", first_event_long)
show_step("event", event)
for (name, summary) in pairs(event_summary)
    show_step("event_summary.$name", summary)
end
show_step("result.all", result.all)

@assert windows.group == [1, 2, 3] && unique(data.group) == [1, 3]
@assert events.group == [1, 2]
@assert event.group == [1, 1, 1, 2, 2, 2]
@assert isequal(event, flood_evaluate(Q_obs, Q_sim, time, info_flood; area, at_obs_peak))
println("\nVerified against flood_evaluate.")
