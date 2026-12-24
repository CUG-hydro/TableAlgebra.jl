using Statistics: mean as statistics_mean

using Base.Broadcast: Broadcasted, DefaultArrayStyle, combine_eltypes

# Honor custom broadcast lowering, but compile only a dense loop for a new
# scalar function. Let Base handle widening, bit packing and custom axes.
column_broadcast(f, args...) = broadcast(f, args...)
column_broadcast(f::F, x::Vector, y) where F = materialize_column(Base.broadcasted(f, x, y))
column_broadcast(f::F, x::Vector, y::AbstractArray) where F = broadcast(f, x, y)

function standard_calendar_dispatch(world, @nospecialize(x), @nospecialize(fmt))
    X, Y = typeof(x), typeof(fmt)
    R = Base.RefValue{Y}
    standard_method(world, Dates, Base.Broadcast.broadcastable, Tuple{Y}) &&
        standard_method(world, Base.Broadcast, Base.Broadcast._broadcast_getindex,
                        Tuple{R, Int}) &&
        standard_method(world, Base.Broadcast, Base.Broadcast._broadcast_getindex,
                        Tuple{R, CartesianIndex}) &&
        standard_method(world, Base.Broadcast, Base.Broadcast.broadcasted,
                        Tuple{typeof(Dates.format), X, Y}) &&
        standard_method(world, Base.Broadcast, Base.Broadcast.broadcasted,
                        Tuple{DefaultArrayStyle{1}, typeof(Dates.format), X, R}) &&
        standard_method(world, Base.Broadcast, Base.Broadcast.combine_styles, Tuple{X, R})
end

function column_broadcast(f::typeof(Dates.format),
                          x::Union{Vector{Date},Vector{DateTime}}, fmt::Dates.DateFormat)
    @nospecialize f fmt
    tokens = fmt.tokens
    F = Dates.DateFormat{S,typeof(tokens)} where S
    tokens isa Tuple{Vararg{Union{Dates.DatePart,Dates.Delim}}} && fmt isa F ||
        return materialize_column(Base.broadcasted(f, x, fmt))
    world = ccall(:jl_get_tls_world_age, UInt, ())
    tls = task_local_storage()
    key = (world, typeof(x), typeof(fmt))
    if get(tls, standard_calendar, nothing) !== key
        standard_calendar_dispatch(world, x, fmt) &&
            standard_calendar(world, Tuple{typeof(x),Base.RefValue{typeof(fmt)}},
                              eltype(x), F) ||
            return materialize_column(Base.broadcasted(f, x, fmt))
        tls[standard_calendar] = key
    end
    format_dates(x, tokens, fmt.locale)
end

# For a short column, compiling a loop for each new callback costs more than
# dispatching per element. Only take this path for an unchanged unary broadcast.
function standard_unary_broadcast(world, f, x::Vector)
    T, X = typeof(f), typeof(x)
    standard_method(world, Base.Broadcast, Base.broadcasted, Tuple{T, X}) &&
        standard_method(world, Base.Broadcast, Base.broadcastable, Tuple{X}) &&
        standard_method(world, Base.Broadcast, Base.Broadcast.combine_styles, Tuple{X}) &&
        standard_method(world, Base.Broadcast, Base.Broadcast.broadcasted,
                        Tuple{DefaultArrayStyle{1}, T, X}) &&
        Base.Broadcast.combine_styles(x) === DefaultArrayStyle{1}()
end

function column_broadcast(@nospecialize(f), x::Vector)
    length(x) > 64 && return broadcast_vector(f, x)
    world = ccall(:jl_get_tls_world_age, UInt, ())
    if standard_unary_broadcast(world, f, x)
        R = column_eltype(f, x)
        isconcretetype(R) && R !== Bool && return map_short(f, x, R)
    end
    materialize_column(Base.broadcasted(f, x))
end

broadcast_vector(f::F, x) where F = materialize_column(Base.broadcasted(f, x))

# Specialize the result type calculation, not the loop.
column_eltype(f::F, x) where F = combine_eltypes(f, (x,))

@noinline function map_short(@nospecialize(f), @nospecialize(x::Vector), ::Type{T}) where T
    out = Vector{T}(undef, length(x))
    for i in eachindex(x)
        out[i] = f(x[i])
    end
    out
end

materialize_column(bc) = Base.materialize(bc)

function materialize_column(bc::Broadcasted{DefaultArrayStyle{1},Nothing})
    args = bc.args
    args isa Union{Tuple{Vector},Tuple{Vector,Number}} || return Base.materialize(bc)
    R = combine_eltypes(bc.f, args)
    isconcretetype(R) && R !== Bool || return Base.materialize(bc)
    x = first(args)
    out = Vector{R}(undef, length(x))
    for i in eachindex(x)
        out[i] = length(args) == 1 ? bc.f(x[i]) : bc.f(x[i], args[2][])
    end
    out
end

# DateFormat encodes the literal pattern in its type. Dates renders from
# tokens and locale, but extensions can dispatch on the pattern itself.
const CalendarArgs = Tuple{Union{Vector{Date},Vector{DateTime}},Base.RefValue{<:Dates.DateFormat}}
const CalendarBroadcast = Broadcasted{DefaultArrayStyle{1},Nothing,typeof(Dates.format),<:CalendarArgs}

# Unlike methods(), this checks dispatch in the calling task's world.
function standard_method(world, mod, f, @nospecialize(args))
    ms = Base._methods(f, args, 1, world)
    ms !== nothing && length(ms) == 1 && only(ms).method.module === mod
end

standard_calendar(world, @nospecialize(bc::CalendarBroadcast), D, @nospecialize(F)) =
    standard_calendar(world, typeof(bc.args), D, F)

function standard_calendar(world, @nospecialize(args), D, @nospecialize(F))
    # copy receives instantiated axes; copyto! also sees the style erased.
    A = Tuple{Base.OneTo{Int}}
    C = Broadcasted{DefaultArrayStyle{1},Nothing,typeof(Dates.format),args}
    B = Broadcasted{DefaultArrayStyle{1},A,typeof(Dates.format),args}
    N = Broadcasted{Nothing,A,typeof(Dates.format),args}
    standard_method(world, Base.Broadcast, Base.materialize, Tuple{C}) &&
        standard_method(world, Base.Broadcast, Base.Broadcast.instantiate, Tuple{C}) &&
        standard_method(world, Base.Broadcast, copy, Tuple{B}) &&
        standard_method(world, Base.Broadcast, similar, Tuple{B,Type{String}}) &&
        standard_method(world, Base.Broadcast, similar, Tuple{B,Type{String},A}) &&
        standard_method(world, Base.Broadcast, copyto!, Tuple{Vector{String},B}) &&
        standard_method(world, Base.Broadcast, copyto!, Tuple{Vector{String},N}) &&
        standard_method(world, Base.Broadcast, Base.Broadcast.preprocess, Tuple{Vector{String},N}) &&
        standard_method(world, Dates, Dates.format, Tuple{D,F}) &&
        standard_method(world, Dates, Dates.format, Tuple{D,F,Int}) &&
        standard_method(world, Dates, Dates.format, Tuple{IOBuffer,D,F})
end

Base.@nospecializeinfer @noinline function materialize_column(@nospecialize(bc::CalendarBroadcast))
    x, ref = bc.args
    isassigned(ref) || return Base.materialize(bc)
    fmt = ref[]
    tokens = fmt.tokens
    # Keep just the last checked signature per task. New methods invalidate it.
    tls = task_local_storage()
    world = ccall(:jl_get_tls_world_age, UInt, ())
    key = (world, typeof(bc), typeof(fmt))
    if get(tls, standard_calendar, nothing) !== key
        # Check every spelling of this layout, including the shared one.
        F = Dates.DateFormat{S,typeof(tokens)} where S
        fmt isa F && tokens isa Tuple{Vararg{Union{Dates.DatePart,Dates.Delim}}} &&
            standard_calendar_dispatch(world, x, fmt) &&
            standard_calendar(world, bc, eltype(x), F) || return Base.materialize(bc)
        tls[standard_calendar] = key
    end
    format_dates(x, tokens, fmt.locale)
end

function format_dates(x, tokens::T, locale) where T
    fmt = Dates.DateFormat{Symbol(""),T}(tokens, locale)
    [Dates.format(d, fmt) for d in x]
end

abstract type ColumnOperand end

struct ColumnInput <: ColumnOperand
    index::Int
end

struct ColumnLiteral <: ColumnOperand
    value::Any
end

# Read a captured name at its original position, not when building the query.
struct ColumnRead <: ColumnOperand
    index::Int
end

struct ColumnCall <: ColumnOperand
    f::Any
    args::Vector{ColumnOperand}
    rowwise::Bool
end

# Formula shape is data, not a type. Only the Julia kernels for each operation
# and its argument types specialize; there is no formula-specific row loop.
struct ColumnProgram <: Function
    root::ColumnCall
    reader::Union{Nothing,Function}
end

(p::ColumnProgram)(xs...) = evaluate_column(p.root, Any[xs...], p)

evaluate_column(x::ColumnInput, xs, p) = xs[x.index]
evaluate_column(x::ColumnLiteral, xs, p) = x.value
evaluate_column(x::ColumnRead, xs, p::ColumnProgram) = p.reader(x.index)
function evaluate_column(x::ColumnCall, xs, p::ColumnProgram)
    f = x.f isa ColumnRead ? p.reader(x.f.index) : x.f
    if length(x.args) == 1
        a = evaluate_column(x.args[1], xs, p)
        return x.rowwise ? column_broadcast(f, a) : f(a)
    elseif length(x.args) == 2
        a = evaluate_column(x.args[1], xs, p)
        b = evaluate_column(x.args[2], xs, p)
        return x.rowwise ? column_broadcast(f, a, b) : f(a, b)
    end
    args = Any[evaluate_column(arg, xs, p) for arg in x.args]
    x.f === query_compare && return compare_column(args)
    x.rowwise ? broadcast(f, args...) : f(args...)
end

const BaseComparison = Union{map(op -> typeof(getfield(Base, op)), comparisons)...}

# A filter mask discards missing values. Reuse it only for complete inputs.
function compare_column(args)
    op, col, bound = args
    if op[] isa BaseComparison && col isa Union{Vector{Int64},Vector{Float64},Vector{UInt32}} &&
       bound isa Union{Int64,Float64} && comparison_present(bound) &&
       !isempty(col) && all(comparison_present, col)
        mask = trues(length(col))
        apply_column_filter!(mask, LiteralFilter(op[], bound), col)
        return mask
    end
    broadcast(query_compare, op, col, bound)
end

# Closed programs embed checked constants. Open programs store only slot indices,
# so captured locals and shadowed operators can change between groups.
function column_operand(x, inputs, bindings)
    if x isa Symbol
        i = findfirst(==(x), inputs)
        return isnothing(i) ? nothing : ColumnInput(i)
    elseif x isa QuoteNode
        return ColumnLiteral(x.value)
    elseif x isa Union{Number,Char,String,Nothing,Missing}
        return ColumnLiteral(x)
    elseif Meta.isexpr(x, :escape, 1)
        name = x.args[1]
        name isa Symbol || return nothing
        bindings isa Vector && return column_read!(bindings, x)
        name in (:missing, :nothing, :NaN, :Inf) || return nothing
        return ColumnLiteral(column_binding!(bindings, name))
    elseif !Meta.isexpr(x, :call) || isempty(x.args)
        return nothing
    end

    f, args = first(x.args), x.args[2:end]
    rowwise = f === :broadcast
    if rowwise
        isempty(args) && return nothing
        f = popfirst!(args)
    end
    if bindings isa Vector && Meta.isexpr(f, :escape, 1)
        name = f.args[1]
        # Dotted operators rely on Julia's broadcast lowering, not a binding named .+.
        if name isa Symbol
            startswith(String(name), '.') && return nothing
        elseif !(Meta.isexpr(name, :., 2) && name.args[2] isa QuoteNode)
            return nothing
        end
        f = column_read!(bindings, f)
    elseif rowwise
        if Meta.isexpr(f, :escape, 1)
            name = f.args[1]
            name isa Symbol && name in row_calls || return nothing
            f = column_binding!(bindings, name)
        elseif f === :query_compare
            f = query_compare
        elseif f === :case_pick
            f = case_pick
        elseif !(any(g -> f === g, values(row_helpers)) || f === (&) || f === (|))
            return nothing
        end
    elseif Meta.isexpr(f, :escape, 1) && length(args) == 1
        name = f.args[1]
        name isa Symbol && name in (reductions..., :length, :skipmissing, :prod) || return nothing
        f = column_binding!(bindings, name)
    elseif f === :Ref && length(args) == 1 && Meta.isexpr(args[1], :escape, 1)
        name = args[1].args[1]
        name isa Symbol && name in comparisons || return nothing
        op = bindings isa Vector ? column_read!(bindings, only(args)) : ColumnLiteral(column_binding!(bindings, name))
        return ColumnCall(Ref, ColumnOperand[op], false)
    else
        return nothing
    end

    operands = ColumnOperand[]
    for arg in args
        operand = column_operand(arg, inputs, bindings)
        isnothing(operand) && return nothing
        push!(operands, operand)
    end
    ColumnCall(f, operands, rowwise)
end

function column_read!(readers, x)
    i = findfirst(==(x), readers)
    isnothing(i) || return ColumnRead(i)
    push!(readers, x)
    ColumnRead(length(readers))
end

function column_binding!(bindings, name)
    f = name === :mean ? statistics_mean : getfield(Base, name)
    bindings[name] = f
end

# A summary shares one set of slots, including shadowed keyword reductions.
struct SummaryBindings
    reader::Symbol
    slots::Vector{Expr}
end

function column_reader(slots)
    slot = gensym(:slot)
    lookup = last(slots)
    for i in length(slots)-1:-1:1
        lookup = Expr(:if, :($slot === $i), slots[i], lookup)
    end
    # Keep captured values type-erased so every query does not specialize its
    # reader method on the concrete types of captured callables and values.
    names = Symbol[]
    for x in slots
        name = x isa Symbol ? x : Meta.isexpr(x, :escape, 1) && x.args[1] isa Symbol ? x.args[1] : nothing
        isnothing(name) || name in names || push!(names, name)
    end
    body = Expr(:block, (Expr(:meta, :nospecialize, name) for name in names)..., lookup)
    # An enclosing macro can bind names outside the caller's module.
    Expr(:->, slot, body)
end

function column_program(body, inputs, fallback, kernel=nothing; summary=nothing)
    bindings = Dict{Symbol,Any}()
    root = column_operand(body, inputs, bindings)
    if !(root isa ColumnCall)
        # Keep plain UDFs callable directly. Post-reduction arithmetic may read
        # captured values (e.g. minimum(t) - !!offset) once per group.
        grouped = !isnothing(summary)
        grouped && !is_call(body, :broadcast) && return fallback
        slots = grouped ? summary.slots : Expr[]
        n = length(slots)
        root = column_operand(body, inputs, slots)
        # Qualified lookups may invoke getproperty; never hoist them over groups.
        if !(root isa ColumnCall) || grouped && any(i -> !(slots[i].args[1] isa Symbol), n+1:length(slots))
            resize!(slots, n)
            return fallback
        end
        reader = grouped ? summary.reader : column_reader(slots)
        return :($ColumnProgram($(QuoteNode(root)), $reader))
    end
    program = QuoteNode(isnothing(kernel) ? ColumnProgram(root, nothing) : kernel)
    isempty(bindings) && return program
    # Only constant caller bindings can be baked into a program. A captured
    # local may change between mutations or groups, even if its value matches now.
    caller = esc(:(@__MODULE__))
    checks = [:($(Expr(:isdefined, esc(name))) && $(esc(name)) === $(QuoteNode(value)))
              for (name, value) in bindings]
    guard = reduce((a, b) -> Expr(:&&, a, b), checks)
    names = QuoteNode(collect(keys(bindings)))
    :($choose_program($guard, $caller, $names, $program, $fallback))
end

# Keep caller-specific closure types out of the shared binding check.
Base.@nospecializeinfer function choose_program(valid, scope, names, program, fallback)
    @nospecialize program fallback
    valid && fieldcount(typeof(fallback)) == 0 || return fallback
    all(name -> isconst(scope, name), names) ? program : fallback
end
