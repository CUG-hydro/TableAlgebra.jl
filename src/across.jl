using DataFrames: combine

struct AcrossColumns{S}
    selector::S
    f::Any
    template::Union{Nothing,String}
    fname::String
end

function across_numeric(x)
    T = Base.nonmissingtype(eltype(x))
    T <: Real && T !== Union{} && T !== Bool
end

function across_mutations(df, keys, a::AcrossColumns)
    selector = a.selector
    selection = selection_sources(df, selector)
    if selector isa Union{Symbol,Tuple{Vararg{Symbol}}}
        isdisjoint(keys, selection) || throw(ArgumentError("across cannot select a grouping column"))
    else
        filter!(!in(keys), selection)
    end
    outputs = if isnothing(a.template)
        selection
    else
        [Symbol(replace(a.template, "{col}" => String(c), "{.col}" => String(c),
                        "{fn}" => a.fname, "{.fn}" => a.fname)) for c in selection]
    end
    allunique(outputs) || throw(ArgumentError("duplicate across output names"))
    isdisjoint(keys, outputs) || throw(ArgumentError("across output conflicts with a grouping column"))
    [Mutation(out, [col], a.f, false) for (col, out) in zip(selection, outputs)]
end

function transform_across!(out, groups, keys, op::AcrossColumns)
    mutations = across_mutations(out, keys, op)
    # One transform reads the pre-across table even when outputs shadow inputs.
    isempty(mutations) || transform!(groups, [m.inputs => m => m.name for m in mutations]; threads=false)
    mutations
end

struct AcrossReduction <: Function
    op::Symbol
    na_rm::Bool
end

function (r::AcrossReduction)(x)
    T = Base.nonmissingtype(eltype(x))
    T <: Real || throw(ArgumentError("expected a numeric column for $(r.op)"))
    op = r.op
    if T === Int64
        op === :sum && return integer_sum(x, r.na_rm)
        op === :mean && return integer_mean(x, r.na_rm)
    end
    value = op === :minimum ? Inf : op === :maximum ? -Inf : 0.0
    count = 0
    for v in x
        skip_na(v, r.na_rm) && continue
        # Sum returns the first NA/NaN; the other reductions give missing precedence.
        ismissing(v) && return missing
        op === :sum && isnan(v) && return NaN
        y = Float64(v)
        value = op === :minimum ? min(value, y) : op === :maximum ? max(value, y) : value + y
        count += 1
    end
    op === :mean ? value / count : value
end

# A summary stores a nested table in one cell. Arrays still require an explicit Ref.
struct AcrossScalar <: Function
    mutation::Mutation
end

function (s::AcrossScalar)(xs...)
    value = s.mutation(xs...)
    value isa AbstractArray &&
        throw(ArgumentError("summary $(s.mutation.name) must return one value per group; use Ref to store a collection"))
    value isa Ref ? value : Ref(value)
end

function grouped_reductions(df, keys, mutations, outputs, native)
    isempty(keys) && return nothing
    all(is_reduction, mutations) || return nothing
    type_of(col) = Base.nonmissingtype(eltype(df[!, col]))
    all(k -> type_of(k) in (String, Int64), keys) || return nothing
    inputs = copy(keys)
    steps = [Step(12, i - 1) for i in eachindex(keys)]
    for m in mutations
        if isnothing(m.f)
            push!(steps, Step(13))
        else
            col = only(m.inputs)
            T = type_of(col)
            T in (Int64, Float32, Float64) || return nothing
            T === Float32 && (native = false)
            idx = findfirst(==(col), inputs)
            if isnothing(idx)
                push!(inputs, col)
                idx = length(inputs)
            end
            op = findfirst(==(m.f.op), reductions)
            push!(steps, Step(13 + op, idx - 1, m.f.na_rm))
        end
    end
    names = vcat(keys, outputs)
    # Dense packed keys need neither a temporary table nor a second grouping pass.
    partition = dense_partition(packed_codes(df, keys))
    isnothing(partition) || return reduce_partitioned_groups(df, inputs, steps, names, keys, partition)
    native && !native_ready() && return nothing
    run_plan(df, inputs, steps, names; native)
end

function across_summarise(df, keys, operations; temporary=false, native=true)
    mutations = Mutation[]
    for op in operations
        op isa Mutation ? push!(mutations, op) : append!(mutations, across_mutations(df, keys, op))
    end
    summarise_mutations(df, keys, mutations, temporary, native)
end

function scalar_first(df, m)
    m.f === first && !m.rowwise && length(m.inputs) == 1 || return false
    col = df[!, only(m.inputs)]
    col isa Vector{<:Union{Number,AbstractString,Symbol}} && isconcretetype(eltype(col))
end

function summary_specs(df, mutations)
    Pair[isnothing(m.f) ? nrow => m.name : mutation_source(df, m, AcrossScalar(m)) for m in mutations]
end

function first_summary(df, keys, groups, mutations)
    rows = group_first_rows(groups)
    out = gather_rows(df, rows, keys)
    for m in mutations
        out[!, m.name] = df[rows, only(m.inputs)]
    end
    out
end

reduction(m::Mutation) = m.f::AcrossReduction
same_reduction_input(a::Mutation, b::Mutation) =
    b.f isa AcrossReduction && a.inputs == b.inputs && a.f.na_rm == b.f.na_rm

is_reduction(m::Mutation) = isnothing(m.f) || m.f isa AcrossReduction
is_kernel(m::Mutation) = is_reduction(m) || m.f isa ColumnProgram

# Keep output order: a callback may replace the input of a later reduction.
# Standard kernels read the same row views as DataFrames' scalar callbacks.
function mixed_summary(df, keys, groups, mutations, outputs)
    rows = group_row_views(groups)
    out = gather_rows(df, first.(rows), keys)
    i = 1
    while i <= length(mutations)
        m = mutations[i]
        if isnothing(m.f)
            out[!, m.name] = UInt32.(length.(rows))
        elseif m.f isa AcrossReduction
            i = reduce_column!(out, df[!, only(m.inputs)], rows, mutations, outputs, i)
            continue
        elseif m.f isa ColumnProgram && (result = reduce_program(m, df, rows)) !== nothing
            out[!, m.name] = result
        else
            # Batch remaining callbacks, preserving type widening and Ref cells.
            j = something(findnext(is_kernel, mutations, i + 1), length(mutations) + 1)
            specs = summary_specs(df, @view(mutations[i:j-1]))
            values = combine(groups, specs; keepkeys=false, threads=false)
            for name in propertynames(values)
                out[!, name] = values[!, name]
            end
            i = j
            continue
        end
        i += 1
    end
    out
end

function summarise_mutations(source, keys, mutations::Vector{Mutation}, temporary, native=true)
    df = group_source(source)
    outputs = [m.name for m in mutations]
    allunique(outputs) || throw(ArgumentError("duplicate summary output names"))
    temporary || isdisjoint(keys, outputs) || throw(ArgumentError("summary output conflicts with a grouping column"))
    if isempty(mutations)
        isempty(keys) && return DataFrame()
        temporary && return distinct_table(df, keys)
        return sort!(unique(df[:, keys]), keys)
    end
    if !isempty(keys) && nrow(df) == 0
        # There are no groups: do not probe a caller's UDF on a synthetic row set.
        out = df[:, keys]
        for m in mutations
            T = isnothing(m.f) ? UInt32 : m.f isa AcrossReduction ? typeof(m(df[!, only(m.inputs)])) :
                m.f isa DistinctCount ? Int : Any
            out[!, m.name] = T[]
        end
        return out
    end
    # Rust emits sorted keys; per-operation grouping uses first appearance instead.
    if !temporary
        result = grouped_reductions(df, keys, mutations, outputs, native)
        isnothing(result) || return result
    end
    # Match Polars' numeric key equality, keeping the first original key as the label.
    table, by = comparison_keys(df, keys)
    groups = if source isa GroupedDataFrame && by === keys
        source
    else
        isempty(by) ? df : groupby(table, by; sort=!temporary)
    end
    if groups isa GroupedDataFrame && df isa DataFrame && isempty(colmetadatakeys(df)) &&
       isdisjoint(keys, outputs) && any(is_kernel, mutations)
        return mixed_summary(df, keys, groups, mutations, outputs)
    end
    # Only plain scalar projections can bypass callback validation and type widening.
    if groups isa GroupedDataFrame && length(groups) > 0 && isempty(colmetadatakeys(df)) &&
       all(m -> scalar_first(df, m), mutations)
        return first_summary(df, keys, groups, mutations)
    end
    specs = summary_specs(df, mutations)
    out = if by === keys && isdisjoint(keys, outputs)
        # Dynamic callback specs obscure combine's concrete result from later verbs.
        combine(groups, specs; threads=false)::DataFrame
    else
        # Take original key values from each group's first row, even for a view.
        rows = zeros(Int, length(groups))
        for (row, id) in enumerate(groupindices(groups))
            iszero(rows[id]) && (rows[id] = row)
        end
        result = df[rows, keys]
        values = combine(groups, specs; keepkeys=false, threads=false)
        for name in outputs
            result[!, name] = values[!, name]
        end
        result
    end
    for m in mutations
        isnothing(m.f) && (out[!, m.name] = UInt32.(out[!, m.name]))
    end
    out
end

function across_options(options)
    result = Dict{Symbol,Any}()
    for opt in options
        Meta.isexpr(opt, :kw, 2) || throw(ArgumentError("expected an across keyword: $opt"))
        key, value = opt.args
        valid = key === :names && value isa String || key === :na_rm && value isa Bool
        valid && key isa Symbol && !haskey(result, key) ||
            throw(ArgumentError("invalid or repeated across option: $opt"))
        result[key] = value
    end
    result
end

# Keep an omitted keyword distinct from explicit false for user-defined functions.
function across_na_rm(f, options)
    outer = get(options, :na_rm, nothing)
    Meta.isexpr(f, :call) || return outer
    args = ordered_args(f)
    isempty(args) && return outer
    inner = parse_na_rm(args)
    isnothing(outer) && !isnothing(inner) || throw(ArgumentError("expected one na_rm option for $(first(f.args))"))
    inner
end

function across_function(f, options, verb)
    name = Meta.isexpr(f, :call) ? first(f.args) : f
    if name in reductions && (verb === :summarise || haskey(options, :na_rm) || name !== f)
        na_rm = across_na_rm(f, options)
        reduction = :(AcrossReduction($(QuoteNode(name)), $(something(na_rm, false))))
        f = esc(name)
        fallback = isnothing(na_rm) ? f : :(x -> $f(x; na_rm=$na_rm))
        return :($(builtin_binding(name)) ? $reduction : $fallback)
    end
    haskey(options, :na_rm) && throw(ArgumentError("na_rm requires a built-in reduction"))
    verb === :summarise && (f === :n || is_call(f, :n) && length(f.args) == 1) ? nothing : esc(f)
end

function across_call(arg, verb)
    args = ordered_args(arg)
    pos = filter(a -> !Meta.isexpr(a, :kw), args)
    length(pos) == 2 || throw(ArgumentError("expected across(selector, function)"))
    selector, f = pos
    options = across_options(filter(a -> Meta.isexpr(a, :kw), args))
    callable = across_function(f, options, verb)
    name = Meta.isexpr(f, :call) ? first(f.args) : f
    :(AcrossColumns($(selector_expr(selector)), $callable,
                    $(get(options, :names, nothing)), $(name isa Symbol ? String(name) : "")))
end

struct KeywordReduction <: Function
    reader::Function
    slot::Int
    na_rm::Bool
end

(r::KeywordReduction)(x) = r.reader(r.slot)(x; na_rm=r.na_rm)

function keyword_mutation(m::Mutation, reader, slot, builtin)
    builtin && return m
    Mutation(m.name, m.inputs, KeywordReduction(reader, slot, reduction(m).na_rm), false)
end

function across_summary_assignment(arg, summary)
    Meta.isexpr(arg, :kw, 2) && first(arg.args) isa Symbol || throw(ArgumentError("expected name = f(column, ...)"))
    name, rhs = arg.args
    if is_call(rhs, :n_distinct)
        return distinct_summary_assignment(arg)
    elseif is_call(rhs, :n) && length(rhs.args) == 1
        return QuoteNode(Mutation(name, Symbol[], nothing, false))
    elseif Meta.isexpr(rhs, :call) && first(rhs.args) in reductions
        op = first(rhs.args)
        args = ordered_args(rhs)
        cols = filter(x -> !Meta.isexpr(x, :kw), args)
        length(cols) == 1 && only(cols) isa Symbol || return mutation(arg; summary)
        na_rm = parse_na_rm(opt for opt in args if Meta.isexpr(opt, :kw))
        isnothing(na_rm) && return mutation(arg; summary)
        builtin = QuoteNode(Mutation(name, [only(cols)], AcrossReduction(op, na_rm), false))
        guard = builtin_binding(op)
        if length(args) == 1 || only(cols) in column_constants
            return :($guard ? $builtin : $(mutation(arg)))
        end
        slot = column_read!(summary.slots, esc(op))
        return :(keyword_mutation($builtin, $(summary.reader), $(slot.index), $guard))
    end
    mutation(arg; summary)
end

function across_expr(df_expr, keys_expr, verb::Symbol, args; temporary=false, native=true)
    summary = SummaryBindings(gensym(:reader), Expr[])
    ordinary(arg) = verb === :summarise ? across_summary_assignment(arg, summary) : mutation(arg)
    operations = [is_call(arg, :across) ? across_call(arg, verb) : ordinary(arg) for arg in args]
    if verb === :summarise
        across = any(arg -> is_call(arg, :across), args)
        ops = across ? Expr(:tuple, operations...) : :(mutation_list($(operations...)))
        if !isempty(summary.slots)
            ops = :(let
                        $(summary.reader) = $(column_reader(summary.slots))
                        $ops
                    end)
        end
        across || return :(summarise_mutations($df_expr, $keys_expr, $ops, $temporary, $native))
        return :(across_summarise($df_expr, $keys_expr, $ops; temporary=$temporary, native=$native))
    end
    ops = Expr(:tuple, operations...)
    outputs = verb === :transmute ? :(Symbol[]) : nothing
    :(mutate_columns!(DataFrame($df_expr), $keys_expr, $ops, $outputs; temporary=$temporary))
end
