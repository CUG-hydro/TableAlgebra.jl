using TableAlgebra: @dplyr, Q2R, melt_list, which_max
using DataFrames: AbstractDataFrame, DataFrame
using Dates: Date, DateTime
using NaNStatistics: nanextrema, nanmaximum, nansum

function flood_eval_row(obs::Real, sim::Real, err_permit::Real)
    err = sim - obs
    passed = isnan(err) ? missing : abs(err) <= err_permit
    DataFrame(; obs, sim, err, err_permit, passed)
end

# 洪峰流量：实测变幅的 20%，且不少于实测洪峰流量的 5%。
function eval_Qmax(Qobs::V, Qsim::V; at_obs_peak::Bool=false) where {T<:AbstractFloat,V<:AbstractVector{T}}
    obs_min, obs_max = nanextrema(Qobs)
    trs = max(0.2 * (obs_max - obs_min), 0.05 * obs_max)

    if at_obs_peak
        t_peak_obs = which_max(Qobs)
        sim_max = Qsim[t_peak_obs]
    else
        sim_max = nanmaximum(Qsim)
    end
    flood_eval_row(obs_max, sim_max, trs)
end

# 先按起报到实测洪峰的时距取 30%；如果算出来太小，就用 3 小时或一个计算步长兜底。
function eval_Qtime(Qobs::V, Qsim::V) where {T<:AbstractFloat,V<:AbstractVector{T}}
    obs = which_max(Qobs)
    sim = which_max(Qsim)
    err_permit = 0.3 * obs < 1 ? 1.0 : 3.0
    flood_eval_row(obs, sim, err_permit)
end

function eval_Runoff(Qobs::V, Qsim::V; area::Real, dt::Integer=24) where {T<:AbstractFloat,V<:AbstractVector{T}}
    # 和 hydroTools::Q2R 一致，默认步长为 24 小时。
    R_obs = Q2R(nansum(Qobs), area; dt)
    R_sim = Q2R(nansum(Qsim), area; dt)
    flood_eval_row(R_obs, R_sim, clamp(0.2 * R_obs, 3.0, 20.0))
end

# one event
function _flood_evaluate(Qobs::V, Qsim::V;
    area::Real, dt::Integer=24,
    at_obs_peak::Bool=false) where {T<:AbstractFloat,V<:AbstractVector{T}}

    Qmax = eval_Qmax(Qobs, Qsim; at_obs_peak)
    Qtime = eval_Qtime(Qobs, Qsim)
    R = eval_Runoff(Qobs, Qsim; area, dt)
    melt_list((; Qmax, Qtime, R); by=:type)
end

"""
    flood_evaluate(Q_obs, Q_sim, time, info_events; area=322, dt=24, at_obs_peak=false)

Note: one site per call!

# Arguments
- `info_events` : event windows with `group_name`, `date_beg`, and `date_end` columns.
- `area`        : catchment area in km², used to convert discharge to runoff depth.
- `dt`          : time step in hours, used to convert discharge to runoff depth.
- `at_obs_peak` : if true, the simulated peak is taken at the observed peak time,
  otherwise the simulated peak is taken at the simulated peak time.
"""
function flood_evaluate(df::AbstractDataFrame, info_events::AbstractDataFrame;
    area::Real=322, dt::Integer=24, at_obs_peak::Bool=false)
    score(obs, sim) = _flood_evaluate(obs, sim; area, dt, at_obs_peak)

    windows = @dplyr info_events |> mutate(group=row_number())
    data = FilterData_events(df, windows)

    @dplyr data |>
        group_by(group, group_name) |>
        summarise(scores=score(Q_obs, Q_sim)) |>
        mutate(group=row_number()) |>
        unnest(scores)
end

function flood_evaluate(Q_obs::V, Q_sim::V, time::AbstractVector{<:Union{Date,DateTime}},
    info_events::AbstractDataFrame; kw...) where {T<:AbstractFloat,V<:AbstractVector{T}}
    df = DataFrame(; time, Q_obs, Q_sim)
    flood_evaluate(df, info_events; kw...)
end
