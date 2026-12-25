using DataFrames: AbstractDataFrame
using Dates: FixedPeriod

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
    events, rows = Int[], Int[]
    time = df.time
    ordered = issorted(time)
    for (i, event) in enumerate(eachrow(info_events))
        lo, hi = event.date_beg, event.date_end
        matches = if ordered
            searchsortedfirst(time, lo):searchsortedlast(time, hi)
        else
            findall(t -> lo <= t <= hi, time)
        end
        append!(events, Iterators.repeated(i, length(matches)))
        append!(rows, matches)
    end
    hcat(info_events[events, [:group, :group_name]], df[rows, :]; copycols=false)
end
