# Try direct addressing with one shared accumulator. Otherwise use
# the same partition for any number of keys, summaries and literal filters.
function run_grouped(df, inputs, steps, outputs)
    parts = grouped_steps(df, inputs, steps, outputs)
    isnothing(parts) && return nothing
    filters, summary, post = parts

    keep = isempty(filters) ? nothing : filter_steps(df, inputs, filters)
    out = reduce_dense_groups(df, inputs, summary, outputs, keep)

    keys = ()  # Direct accumulation already emits rows in key order.
    if isnothing(out)
        data = isnothing(keep) ? df : gather_rows(df, findall(keep), inputs)
        isempty(data) && return nothing
        keys = outputs[1:count(is_key_step, summary)]
        # A later arrange frees DataFrames to choose its cheapest grouping order.
        partition = partition_rows(data, keys; sort=isempty(post) ? true : nothing)
        out = reduce_partitioned_groups(data, inputs, summary, outputs, keys, partition)
    end

    isempty(post) && return out
    finish_grouped(out, outputs, post, keys)
end

# Direct path: counts and values are indexed by key, without a row permutation.
function reduce_dense_groups(df, inputs, steps, outputs, keep)
    key = df[!, outputs[1]]
    key isa Vector{Int64} || return nothing
    agg = shared_accumulator(steps)
    isnothing(agg) && return nothing
    x = agg.op == 13 ? key : df[!, inputs[agg.column + 1]]
    x isa Vector{Int64} || return nothing

    groups = accumulate_groups(key, x, keep, agg.op)
    isnothing(groups) && return nothing
    lo, counts, values = groups

    ids = findall(!iszero, counts)
    out = DataFrame()
    out[!, outputs[1]] = (ids .- 1) .+ lo
    for i in 2:length(outputs)
        op = steps[i].op
        out[!, outputs[i]] = if op == 13
            counts[ids]
        elseif op == 14
            [integer_mean(values[g], counts[g]) for g in ids]
        elseif op == 15
            [checked_sum(values[g]) for g in ids]
        else
            [Float64(values[g]) for g in ids]
        end
    end
    out
end

# Every group has a count. Mean and sum over the same column share one exact sum.
function shared_accumulator(steps)
    agg = Step(13)
    for s in @view steps[2:end]
        is_key_step(s) && return nothing  # A second key needs a partition.
        s.op == 13 && continue
        required = Step(s.op == 14 ? 15 : s.op, s.column)
        agg.op == 13 || agg == required || return nothing
        agg = required
    end
    agg
end

# A dense integer key is its own group index. Occupied slots are already in key order.
function accumulate_groups(keys::Vector{Int64}, x::Vector{Int64}, keep, op::UInt32)
    bounds = dense_bounds(keys)
    isnothing(bounds) && return nothing
    lo, span = bounds
    counts = zeros(UInt32, span)
    values = op == 13 ? Int128[] : zeros(Int128, span)
    rows = isnothing(keep) ? eachindex(keys, x) : findall(keep)
    for i in rows
        g = Int(keys[i] - lo) + 1
        counts[g] += 1
        op == 13 && continue
        v = x[i]
        if counts[g] == 1
            values[g] = v
        elseif op == 16
            values[g] = min(values[g], v)
        elseif op == 17
            values[g] = max(values[g], v)
        else
            values[g] += v
        end
    end
    lo, counts, values
end

# Partitioned path: each range selects a group of row indices shared by all reductions.
function reduce_partitioned_groups(df, inputs, steps, outputs, keys, partition)
    rows, ranges = partition
    out = gather_rows(df, [rows[first(r)] for r in ranges], keys)
    groups = (view(rows, r) for r in ranges)
    i = length(keys) + 1
    while i <= length(outputs)
        s = steps[i]
        if s.op == 13
            out[!, outputs[i]] = UInt32.(length.(ranges))
            i += 1
        else
            col = df[!, inputs[s.column + 1]]
            i = reduce_column!(out, col, groups, steps, outputs, i)
        end
    end
    out
end

# Iterating a GroupedDataFrame copies the row ids of every group. Isolate
# access to DataFrames' lazy partition here and only borrow it for reading.
function group_row_views(groups)
    rows, starts, stops = groups.idx, groups.starts, groups.ends
    [view(rows, starts[i]:stops[i]) for i in eachindex(starts)]
end

# Read one representative per group without materializing the row permutation.
function group_first_rows(groups)
    ids = groups.groups
    remaining = length(groups)
    rows = zeros(Int, remaining)
    @inbounds for i in eachindex(ids)
        id = ids[i]
        id > 0 && iszero(rows[id]) || continue
        rows[id] = i
        remaining -= 1
        iszero(remaining) && break
    end
    rows
end

# Share this kernel between grouped mutations and compound summaries.
@noinline reduce_groups(f, col, groups) = [f(view(col, rows)) for rows in groups]

reduction(s::Step) = AcrossReduction(reductions[s.op - 13], !iszero(s.value))
same_reduction_input(a::Step, b::Step) = b.op != 13 && a.column == b.column && a.value == b.value

# Only adjacent reductions with the same NA policy can share a scan. Never
# move a read across a callback, or alias the columns of repeated outputs.
function reduce_column!(out, col, groups, specs, names, i)
    spec = specs[i]
    f = reduction(spec)
    j = i + 1
    # Without na_rm, sum and extrema have different missing/NaN precedence.
    if j > length(specs) || !same_reduction_input(spec, specs[j]) ||
       !(col isa Vector) || !(Base.nonmissingtype(eltype(col)) in (Int64, Float32, Float64)) ||
       (!f.na_rm && Missing <: eltype(col)) || reduction(specs[j]).op === f.op
        out[!, names[i]] = reduce_groups(f, col, groups)
        return j
    end
    ops = Symbol[f.op, reduction(specs[j]).op]
    j += 1
    while j <= length(specs) && same_reduction_input(spec, specs[j])
        op = reduction(specs[j]).op
        op in ops && break
        push!(ops, op)
        j += 1
    end
    values = reduce_together(col, groups, ops, f.na_rm)
    for (k, op) in enumerate(ops)
        out[!, names[i+k-1]] = values[op]
    end
    j
end

# Allocate only the requested output columns. Integer means use the full
# Int128 total; only an explicit sum must fit in Int64.
function reduce_together(col, groups, ops, na_rm)
    n = length(groups)
    integer = Base.nonmissingtype(eltype(col)) === Int64
    lo = Vector{Float64}(undef, :minimum in ops ? n : 0)
    hi = Vector{Float64}(undef, :maximum in ops ? n : 0)
    avg = Vector{Float64}(undef, :mean in ops ? n : 0)
    sums = Vector{integer ? Int64 : Float64}(undef, :sum in ops ? n : 0)
    extrema_needed = !isempty(lo) || !isempty(hi)
    total_needed = !isempty(avg) || !isempty(sums)
    for (i, rows) in enumerate(groups)
        low, high = Inf, -Inf
        total = integer ? Int128(0) : 0.0
        count = 0
        for row in rows
            v = col[row]
            skip_na(v, na_rm) && continue
            if extrema_needed
                y = Float64(v)
                low = min(low, y)
                high = max(high, y)
            end
            if total_needed
                total += v
                count += 1
            end
        end
        isempty(lo) || (lo[i] = low)
        isempty(hi) || (hi[i] = high)
        isempty(avg) || (avg[i] = Float64(total) / count)
        isempty(sums) || (sums[i] = integer ? checked_sum(total) : total)
    end
    (minimum=lo, maximum=hi, mean=avg, sum=sums)
end

function partition_rows(df, keys; sort)
    if length(keys) == 1
        partition = dense_partition(df[!, only(keys)])
        isnothing(partition) || return partition
    end
    groups = groupby(df, keys; sort)
    group_partition(groupindices(groups), 1, length(groups))
end

# Dense integer keys (including packed strings) already encode sorted group ids.
function dense_partition(ids)
    ids isa Vector{Int64} || return nothing
    bounds = dense_bounds(ids)
    isnothing(bounds) && return nothing
    rows, ranges = group_partition(ids, bounds...)
    rows, filter!(!isempty, ranges)
end

# Stable counting sort: one row buffer instead of a growing vector per group.
function group_partition(ids, lo, span)
    offsets = zeros(Int, span + 1)
    @inbounds for id in ids
        offsets[id - lo + 1] += 1
    end
    cumsum!(offsets, offsets)
    rows = Vector{Int}(undef, length(ids))
    @inbounds for i in reverse(eachindex(ids))
        slot = ids[i] - lo + 1
        rows[offsets[slot]] = i
        offsets[slot] -= 1
    end
    rows, [offsets[i]+1:offsets[i+1] for i in 1:span]
end

function dense_bounds(keys::Vector{Int64}, capacity=length(keys))
    isempty(keys) && return Int64(1), 0
    lo, hi = extrema(keys)
    span = Int128(hi) - lo + 1
    span <= capacity ? (lo, Int(span)) : nothing
end

is_key_step(s::Step) = s.op == 12

# Row filters | one step per output (keys first) | optional group filters and arrange.
# Only the first two segments reference input columns. Inline to avoid boxing the three views.
@inline function grouped_steps(df, inputs, steps, outputs)
    df isa DataFrame && nrow(df) <= typemax(UInt32) || return nothing
    first_key = findfirst(s -> s.op >= 12, steps)
    isnothing(first_key) && return nothing
    is_key_step(steps[first_key]) || return nothing
    first_post = first_key + length(outputs)
    for s in @view steps[1:first_post-1]
        s.op == 13 && continue
        name = inputs[s.column + 1]
        hasproperty(df, name) || return nothing
        col = df[!, name]
        col isa Vector || return nothing
        T = Base.nonmissingtype(eltype(col))
        T in (is_key_step(s) ? (Int64, String) : (Int64, Float32, Float64)) || return nothing
    end
    filters = @view steps[1:first_key-1]
    summary = @view steps[first_key:first_post-1]
    post = @view steps[first_post:end]
    filters, summary, post
end

function finish_grouped(out, outputs, post, keys)
    first_order = findfirst(s -> s.op >= 30, post)
    isnothing(first_order) && return nothing
    if first_order > 1
        mask = filter_steps(out, outputs, @view post[1:first_order-1])
        isnothing(mask) && return nothing
        out = gather_rows(out, findall(mask))
    end
    specs = [(outputs[s.column + 1], !iszero(s.value)) for s in @view post[first_order:end]]
    # Sort only surviving groups. Their keys break ties as in a stable arrange.
    for key in keys
        push!(specs, (key, false))
    end
    arrange_table(out, Tuple(specs))
end

function filter_steps(df, names, steps)
    keep = trues(nrow(df))
    for s in steps
        col = df[!, names[s.column + 1]]
        col isa PrimitiveFilterColumn || return nothing
        step_filter!(keep, col, s)
    end
    keep
end

# Both filter ranges use the same six comparisons, first with integer then real bounds.
function step_filter!(keep, col, s)
    code = Int(s.op) % 18
    op = getfield(Base, comparisons[code % 6 + 1])
    value = code < 6 ? step_int(s) : step_float(s)
    f = LiteralFilter(op, value)
    if col isa PrimitiveFilterColumn
        apply_column_filter!(keep, f, col)
    else
        apply_filter_result!(keep, f(col))
    end
end
