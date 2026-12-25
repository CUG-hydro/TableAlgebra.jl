using TableAlgebra
import Dates: FixedPeriod
include("flood_common.jl")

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
