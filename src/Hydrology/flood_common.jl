using DataFrames, Dates, Printf, Statistics

const EventWindow = Union{Period,Tuple{Period,Period},AbstractVector{<:Period}}

days(x::Period) = x / Day(1)
day_label(x::Real) = @sprintf("%.1f days", x)

function event_ids(dates::AbstractVector, gap_max::Dates.FixedPeriod)
    ids = zeros(Int, length(dates))
    @inbounds for i in 2:length(dates)
        ids[i] = ids[i-1] + (dates[i] - dates[i-1] > gap_max)
    end
    ids
end

# 有序序列只查找窗口边界；无序序列按原行序判断，不改变分组顺序。
function interval_mask(dates::AbstractVector, starts::AbstractVector, stops::AbstractVector)
    keep = falses(length(dates))
    ordered = issorted(dates)
    @inbounds for (lo, hi) in zip(starts, stops)
        if ordered
            keep[searchsortedfirst(dates, lo):searchsortedlast(dates, hi)] .= true
        else
            for i in eachindex(dates)
                keep[i] |= lo <= dates[i] <= hi
            end
        end
    end
    keep
end

function remove_dry_events(data::AbstractDataFrame, info_flood::AbstractDataFrame)
    bad = @dplyr data |>
        group_by(group, group_name) |>
        summarise(P=sum(P, na_rm=true)) |>
        filter(P <= 1) |>
        pull(group_name)

    if !isempty(bad)
        data = @dplyr data |> filter(group_name ∉ !!bad)
        info_flood = @dplyr info_flood |> filter(group_name ∉ !!bad)
    end
    data, info_flood
end


"""
    filter_FloodData(df, info_flood; check_P=true)

按洪水事件的起止时间筛选观测记录，包含起止时刻。

- `df`：观测表，必需 `time`（观测时间），不得已有 `group` 或 `group_name` 列。
  `P`（降水量）可选；当 `check_P=true` 且存在 `P` 时，剔除累计降水量不超过 1 的事件。
- `info_flood`：事件表，每行一个事件，必需 `group`（编号）、`group_name`（名称）、
  `date_beg`（开始时间）和 `date_end`（结束时间）。起止时间须能与 `df.time` 比较。
"""
function filter_FloodData(df::AbstractDataFrame, info_flood::AbstractDataFrame; check_P::Bool=true)
    (hasproperty(df, :group) || hasproperty(df, :group_name)) &&
        throw(ArgumentError("input already contains group or group_name"))

    parts = map(eachrow(info_flood)) do e
        rows = e.date_beg .<= df.time .<= e.date_end
        group, group_name = e.group, e.group_name
        @dplyr df[rows, :] |>
            mutate(group = !!group, group_name = !!group_name) |>
            relocate(group, group_name)
    end
    data = isempty(parts) ? hcat(info_flood[:, [:group, :group_name]], df[1:0, :]) : reduce(vcat, parts)

    if check_P && hasproperty(df, :P)
        data, info_flood = remove_dry_events(data, info_flood)
    end
    (; data, info_flood)
end


# config 可直接传入 YAML.load_file 读取的站点配置。
function get_config(site::AbstractString, config::AbstractDict)
    c = get(config, site, get(config, "default", nothing))
    isnothing(c) && return (Q_min=15, Q_peak=100, q_max=250, prcp_max=50)
    (; Q_min=c["Q_min"], Q_peak=c["Q_peak"], q_max=c["q.max"], prcp_max=c["prcp.max"])
end

function flood_divide(d::AbstractDataFrame, site::AbstractString;
    config::AbstractDict=Dict(), extend::Integer=3,
    fout::Union{Nothing,AbstractString}=nothing, show::Bool=false,
    plot_events::Union{Nothing,Function}=nothing)
    c = get_config(site, config)
    info = detect_flood_events(d.time, d.Q_obs; Q_min=c.Q_min, Q_peak=c.Q_peak,
        gap_max=Day(2), extend=Hour(extend),
        format=dateformat"yyyy.mm.dd")
    (; data, info_flood) = filter_FloodData(d, info)
    if !isnothing(fout)
        isnothing(plot_events) && throw(ArgumentError("fout requires plot_events"))
        height = 2.5 * cld(nrow(info_flood), 4)
        plot_events(data, info_flood, c.prcp_max, c.q_max, fout, 12, height; show)
    end
    data, info_flood
end
