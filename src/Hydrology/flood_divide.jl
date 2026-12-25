using TableAlgebra: @dplyr, date_format, replace_missing
using DataFrames, Dates, Printf, Statistics
using Dates: FixedPeriod

const EventWindow = Union{Period,Tuple{Period,Period},AbstractVector{<:Period}}

days(x::Period) = x / Day(1)
day_label(x::Real) = @sprintf("%.1f days", x)

function remove_dry_events(data::AbstractDataFrame, info_events::AbstractDataFrame)
    bad = @dplyr data |>
        group_by(group, group_name) |>
        summarise(P=sum(P, na_rm=true)) |>
        filter(P <= 1) |>
        pull(group_name)

    if !isempty(bad)
        data = @dplyr data |> filter(group_name ∉ !!bad)
        info_events = @dplyr info_events |> filter(group_name ∉ !!bad)
    end
    data, info_events
end

function FilterData_Floods(df::AbstractDataFrame, info_events::AbstractDataFrame)
    data = FilterData_events(df, info_events)
    hasproperty(data, :P) ? remove_dry_events(data, info_events) : (data, info_events)
end


function detect_groups(df::AbstractDataFrame, inds::AbstractVector{<:Integer};
                       gap_max::FixedPeriod=Day(5), extend::EventWindow=Day(5))
    d = df[inds, :]
    d.group = event_ids(d.date, gap_max)
    left, right = extend isa Period ? (extend, extend) : extend

    @dplyr d |>
        group_by(group) |>
        summarise(date_beg = minimum(date) - !!left,
                  date_end = maximum(date) + !!right,
                  Q_min = minimum(Q, na_rm=true),
                  Q_max = maximum(Q, na_rm=true),
                  Q_mean = mean(Q, na_rm=true)) |>
        mutate(days = days.(date_end - date_beg)) |>
        relocate(days; after=date_end)
end

function detect_flood_events(date::AbstractVector{<:Union{Date,DateTime}},
                             Q::AbstractVector{<:Union{Missing,Real}};
                             Q_min::Real=2, Q_peak::Real=10, gap_max::FixedPeriod=Day(5),
                             extend::EventWindow=Day(5), format::DateFormat=dateformat"yyyy.mm")
    df = DataFrame(; date, Q)
    inds = findall(>(Q_min), replace_missing(Q, NaN))
    events = detect_groups(df, inds; gap_max, extend)
    peaks = @dplyr events |> filter(Q_max > !!Q_peak)

    # 扩展窗口可能重叠，取并集后按实测时间重新分组，不再延伸。
    keep = interval_mask(date, peaks.date_beg, peaks.date_end)
    info = detect_groups(df, keep; gap_max, extend=Day(0))
    @dplyr info |>
        mutate(group = group + 1,
               group_name = date_format(date_beg, !!format),
               label_days = day_label.(days)) |>
        relocate(group_name; after=group) |>
        relocate(label_days; after=days)
end



# config 可直接传入 YAML.load_file 读取的站点配置。
function get_config(site::AbstractString, config::AbstractDict)
    c = get(config, site, get(config, "default", nothing))
    isnothing(c) && return (Q_min=15, Q_peak=100, q_max=250, prcp_max=50)
    (; Q_min=c["Q_min"], Q_peak=c["Q_peak"], q_max=c["q.max"], prcp_max=c["prcp.max"])
end

"""
    flood_divide(d, site; config=Dict(), extend=3)

按流量识别洪水，返回 `(data, info_events)`。`d` 必须包含 `time` 和 `Q_obs`；
若含 `P`（降水量），剔除累计降水量不超过 1 的事件。`extend` 为窗口两端延伸的小时数。
"""
function flood_divide(d::AbstractDataFrame, site::AbstractString;
    config::AbstractDict=Dict(), extend::Integer=3,
    fout::Union{Nothing,AbstractString}=nothing, show::Bool=false,
    plot_events::Union{Nothing,Function}=nothing)
    c = get_config(site, config)
    info = detect_flood_events(d.time, d.Q_obs; Q_min=c.Q_min, Q_peak=c.Q_peak,
        gap_max=Day(2), extend=Hour(extend),
        format=dateformat"yyyy.mm.dd")
    data, info_events = FilterData_Floods(d, info)

    if !isnothing(fout)
        isnothing(plot_events) && throw(ArgumentError("fout requires plot_events"))
        height = 2.5 * cld(nrow(info_events), 4)
        plot_events(data, info_events, c.prcp_max, c.q_max, fout, 12, height; show)
    end
    data, info_events
end
