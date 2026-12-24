# Pointwise numeric operations do not depend on group boundaries. Only reductions
# need group views; expand each group's scalar back to its original row positions.
# Moving operations across groups is safe only for total kernels with fixed result
# types. In particular, keep domain errors and DataFrames' per-group widening in order.
const LiftNumber = Union{Int8,Int16,Int32,Int64,Float16,Float32,Float64}
lift_column(x) = x isa Vector{<:LiftNumber} && isconcretetype(eltype(x))
can_lift(::ColumnInput) = true
can_lift(x::ColumnLiteral) = x.value isa LiftNumber
function can_lift(x::ColumnCall)
    x.rowwise && return x.f in (+, -, *, /, abs, abs2) && all(can_lift, x.args)
    length(x.args) == 1 && only(x.args) isa ColumnInput &&
        x.f in (minimum, maximum, sum, prod, length, statistics_mean)
end

grouped_value(x::ColumnInput, cols, groups) = cols[x.index]
grouped_value(x::ColumnLiteral, cols, groups) = x.value
function grouped_value(x::ColumnCall, cols, groups)
    if x.rowwise
        args = Any[grouped_value(a, cols, groups) for a in x.args]
        return broadcast(x.f, args...)
    end
    group_scalars(x.f, cols[(only(x.args)::ColumnInput).index], groups)
end

function group_scalars(f::F, col, groups) where F
    rows = group_row_views(groups)
    values = reduce_groups(f, col, rows)
    out = similar(values, length(col))
    for (i, group) in enumerate(rows)
        out[group] .= values[i]
    end
    out
end

# In a compound summary, reductions are Julia calls, not AcrossReduction:
# Integer extrema and Float32 sums must keep their native result types.
summary_binding(p::ColumnProgram, f) = f isa ColumnRead ? p.reader(f.index) : f

function summary_operand(x::ColumnOperand, p::ColumnProgram, df, inputs)
    if x isa ColumnCall
        !x.rowwise && length(x.args) == 1 && only(x.args) isa ColumnInput || return nothing
        f = summary_binding(p, x.f)
        f isa Union{typeof(minimum),typeof(maximum),typeof(sum),typeof(statistics_mean)} || return nothing
        col = df[!, inputs[only(x.args).index]]
        temporal = col isa Union{Vector{Date},Vector{DateTime}} && (f === minimum || f === maximum)
        temporal || lift_column(col) || return nothing
        return (f, col)
    end
    v = x isa ColumnLiteral ? x.value : summary_binding(p, x)
    v isa LiftNumber || (v isa Period && parentmodule(typeof(v)) === Dates) || return nothing
    v
end

# Resolve only pure scalar expressions, at their position in the output list.
# An earlier callback may have changed either the input column or a binding.
function reduce_program(m::Mutation, df::DataFrame, rows)
    p = m.f::ColumnProgram
    root = p.root
    root.rowwise && length(root.args) == 2 || return nothing
    op = summary_binding(p, root.f)
    op isa Union{typeof(+),typeof(-),typeof(*),typeof(/)} || return nothing
    a = summary_operand(root.args[1], p, df, m.inputs)
    isnothing(a) && return nothing
    b = summary_operand(root.args[2], p, df, m.inputs)
    isnothing(b) && return nothing
    a isa Tuple || b isa Tuple || return nothing
    lhs = a isa Tuple ? reduce_groups(a[1], a[2], rows) : a
    rhs = b isa Tuple ? reduce_groups(b[1], b[2], rows) : b
    column_broadcast(op, lhs, rhs)
end

function transform_program!(table, m::Mutation)
    grouped = table isa GroupedDataFrame
    df = grouped ? parent(table) : table
    df isa DataFrame && nrow(df) > 0 && !uses_row_context(m) && isempty(colmetadatakeys(df)) || return false
    cols = mutation_columns(df, m.inputs)
    if grouped
        isnothing(m.f.reader) && can_lift(m.f.root) && all(lift_column, cols) || return false
        value = grouped_value(m.f.root, cols, table)
        df[!, m.name] = value isa AbstractVector ? value : fill(value, nrow(df))
    else
        !isempty(cols) && all(c -> c isa Vector, cols) || return false
        # DataFrames checks even untouched columns before calling the function.
        m.f.root.rowwise || all(c -> c isa Union{Vector,BitVector}, eachcol(df)) || return false
        value = evaluate_column(m.f.root, cols, m.f)
        if value isa Union{Vector,BitVector} && length(value) == nrow(df) && !any(c -> c === value, cols)
            df[!, m.name] = value
        else
            # Normalize results that cannot be assigned directly without calling the user's function twice.
            transform!(df, m.inputs => Returns(value) => m.name; threads=false)
        end
    end
    true
end
