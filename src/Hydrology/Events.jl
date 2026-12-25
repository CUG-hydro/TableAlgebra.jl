using DataFrames: AbstractDataFrame
using Dates: FixedPeriod
using TableAlgebra: @dplyr

function event_ids(dates::AbstractVector, gap_max::FixedPeriod)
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


"""
    FilterData_events(df, info_events)

- `df` : with columns of `time`
- `info_events`: with columns of `group`, `group_name`, `date_beg`, `date_end`
"""
function FilterData_events(df::AbstractDataFrame, info_events::AbstractDataFrame)
    parts = map(eachrow(info_events)) do e
        rows = e.date_beg .<= df.time .<= e.date_end
        group, group_name = e.group, e.group_name
        @dplyr df[rows, :] |>
            mutate(group=(!!group), group_name=(!!group_name)) |>
            relocate(group, group_name)
    end
    rbindlist(parts)
end
