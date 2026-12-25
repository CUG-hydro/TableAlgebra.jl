if_else(condition::Bool, yes, no, fallback=missing) = condition ? yes : no
if_else(::Missing, yes, no, fallback=missing) = fallback
missing_if(x, value) = isequal(order_value(x), order_value(value)) ? missing : x

"""
    replace_missing(x, value)

Replace `missing` entries in a column with a scalar or corresponding values
from another column. Equivalent to `coalesce.(x, value)`; `NaN` is preserved.
"""
@noinline replace_missing(x::AbstractVector, value) = coalesce.(x, value)

"""
    which_max(x::AbstractVector)

Return the index of the first maximum, skipping `NaN` and `missing`.
Return `nothing` if there are no valid values.
"""
which_max(x::AbstractVector) = which_extreme(>, x)

"""
    which_min(x::AbstractVector)

Return the index of the first minimum, skipping `NaN` and `missing`.
Return `nothing` if there are no valid values.
"""
which_min(x::AbstractVector) = which_extreme(<, x)

function which_extreme(better, x)
    index = findfirst(!order_missing, x)
    isnothing(index) && return nothing
    @inbounds best = x[index]
    @inbounds for i in nextind(x, index):lastindex(x)
        value = x[i]
        # Strict comparisons reject NaN and keep the first tie.
        if !ismissing(value) && better(value, best)
            index, best = i, value
        end
    end
    index
end

function as_float(value)
    value isa Real && return Float64(value)
    value isa AbstractString ? something(tryparse(Float64, value), missing) : missing
end

as_integer(value::AbstractString) = as_integer(as_float(value))
function as_integer(value)
    value isa Real || return missing
    truncated = floor(value)
    typemin(Int) <= truncated <= typemax(Int) ? Int(truncated) : missing
end

as_string(value) = ismissing(value) ? missing : string(value)

function ntile(values, bins::Integer)
    bins > 0 || throw(ArgumentError("ntile requires a positive number of bins"))
    rows = findall(!order_missing, values)
    sort!(rows; by=i -> order_value(values[i]))
    size, extra = divrem(length(rows), bins)
    boundary = (size + 1) * extra
    out = Vector{Union{Missing,Int}}(missing, length(values))
    for (rank, row) in enumerate(rows)
        out[row] = rank <= boundary ? cld(rank, size + 1) : extra + cld(rank - boundary, size)
    end
    out
end

function shift_column(values, offset::Integer; default=missing, forward=false)
    offset >= 0 || throw(ArgumentError("lag/lead requires a nonnegative offset"))
    n = length(values)
    shift = Int(min(offset, n)) * (forward ? -1 : 1)
    fill = ismissing(default) ? missing : convert(eltype(values), default)
    [1 <= i - shift <= n ? values[i - shift] : fill for i in 1:n]
end

lag(values, offset::Integer=1; default=missing) = shift_column(values, offset; default)
lead(values, offset::Integer=1; default=missing) = shift_column(values, offset; default, forward=true)

case_pick(condition, yes, no) = if_else(condition, yes, no, no)

const row_helpers = (; if_else, missing_if, replace_missing=coalesce, as_float, as_integer, as_string)
const column_helpers = (; ntile, lag, lead)
