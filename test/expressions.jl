import Dates

@testset "query argument normalization" begin
    call = :(mutate(delta=high - low; by=site))
    positional = :(mutate(delta=high - low, by=site))
    @test (@inferred TableAlgebra.query_calls(call)) == TableAlgebra.query_calls(Expr(:block, call))
    @test (@inferred TableAlgebra.ordered_args(call)) == positional.args[2:end]
end

using TableAlgebra: Mutation, query_compare
using Statistics: mean

macro test_expression(rhs)
    TableAlgebra.expression_mutation(:result, rhs)
end

@testset "reusable column expressions" begin
    df = DataFrame(g=["a", "b", "a", "b"], x=[2, missing, 5, 4], y=[3, 1, 2, 5], z=[1., 2., 3., 4.])
    first_formula = @test_expression (x - y) * (z + 1) + x * x
    second_formula = @test_expression y - mean(abs(z - 3))
    @test first_formula.f isa TableAlgebra.ColumnProgram
    @test typeof(first_formula.f) === typeof(second_formula.f)
    @test first_formula.inputs == [:x, :y, :z]
    @test isequal(first_formula(df.x, df.y, df.z), (df.x .- df.y) .* (df.z .+ 1) .+ df.x .* df.x)
    @test second_formula(df.y, df.z) == df.y .- mean(abs.(df.z .- 3))

    result = @dplyr df |> group_by(g) |>
        mutate(score=(y - minimum(abs(y - 3))) * (z + 1), filled=coalesce(x, 0) + sum(skipmissing(x))) |>
        ungroup()
    @test result.score == [6., -3., 8., 15.]
    @test result.filled == [9, 4, 12, 8]
    @test (@dplyr df mutate(a=y - mean(abs(z - 3)))).a == second_formula(df.y, df.z)
    @test isempty((@dplyr df[1:0, :] mutate(a=(x - y) * (z + 1))).a)
    nan = DataFrame(x=[missing, NaN, 2.])
    cmp = @test_expression if_else(x > 1, :high, :low, :unknown)
    @test cmp.f isa TableAlgebra.ColumnProgram
    @test (@dplyr nan mutate(a=if_else(x > 1, :high, :low, :unknown))).a == [:unknown, :unknown, :high]

    let (+) = (-)
        overridden = @test_expression (y + 1) + y
        @test !(overridden.f isa TableAlgebra.ColumnProgram)
        @test (@dplyr df mutate(a=(y + 1) + y)).a == fill(-1, nrow(df))
    end
    let minimum = maximum
        @test (@dplyr df mutate(a=y - minimum(y + 1))).a == df.y .- 6
    end
    let (+) = Base.:+
        change_operator(y) = ((+) = (-); y)
        @test (@dplyr df mutate(b=change_operator(y), a=b + y)).a == zeros(Int, nrow(df))
        (+) = Base.:+
        @test (@dplyr df mutate(b=change_operator(y), a=(b + 1) + y)).a == fill(-1, nrow(df))
    end
    calls = Int[]
    custom(y; shift) = (push!(calls, first(y)); y .+ shift)
    shift = 2
    opaque = @test_expression 2 * custom(y; shift=shift)
    @test !(opaque.f isa TableAlgebra.ColumnProgram)
    @test isempty(calls)
    @test (@dplyr df mutate(a=2 * custom(y; shift=shift))).a == 2 .* (df.y .+ shift)
    @test calls == [3]
end

@testset "late-bound column expressions" begin
    df = DataFrame(g=[1, 1, 2], x=[1, 3, 5])
    offset = 1
    shift(x, n) = x + n
    expr = @test_expression shift.(Base.abs.(x - 2), !!offset)
    @test expr.f isa TableAlgebra.ColumnProgram
    @test expr(df.x) == [2, 2, 4]
    offset = 3
    @test expr(df.x) == [4, 4, 6]

    # Read the function before its arguments, and the bound after the callback.
    let op = (+), limit = 0
        function advance(x)
            op = (-)
            limit += 1
            sum(x)
        end
        result = @dplyr df |> group_by(g) |> mutate(y=op(advance(x), !!limit)) |> ungroup()
        @test result.y == [5, 5, 3]
        @test limit == 2
    end
    threshold = 1.0
    above = @test_expression x > !!threshold
    for x in ([1, 2], [1.0, NaN], [missing, 2.0], Float64[])
        @test isequal(above(x), broadcast(query_compare, Ref(>), x, threshold))
    end
    threshold = NaN
    @test all(ismissing, above(df.x))
    calls = Int[]
    bound() = (push!(calls, 1); 2)
    deferred = @test_expression x + !!bound()
    @test isempty(calls)
    @test deferred(df.x) == [3, 5, 7]
    @test calls == [1]

    # A multi-column filter must read its bound after the callback in each group.
    limit = 0
    bump_limit(x) = (limit += 2; x)
    rows = @dplyr df |> group_by(g) |> filter(bump_limit(x) + g > !!limit) |> ungroup()
    @test rows.x == [3, 5]
    @test limit == 4

    function capture_offset(df, a::Int)
        @dplyr df mutate(y=x + !!a)
        t -> t + a
    end
    add = capture_offset(df, 2)
    @test fieldtypes(typeof(add)) == (Int,)
    @test (@inferred add(3)) == 5
end

struct AliasBroadcast <: Function end
Base.Broadcast.broadcasted(::AliasBroadcast, x::Vector{Int}, ::Int) = x
Base.Broadcast.broadcasted(::AliasBroadcast, x::Vector{Int}) = reverse(x)

@testset "replace_missing" begin
    x = Union{Missing,Float64}[1, missing, NaN]
    @test isequal(replace_missing(x, 0.0), [1.0, 0.0, NaN])
    @test ismissing(x[2])
    @test isequal(replace_missing(x, missing), x)
    @test replace_missing(view(x, 1:2), [3, 4]) == [1, 4]
    @test_throws DimensionMismatch replace_missing(x, [1, 2])

    for col in (Int[], [1, 2], Union{Missing,Int}[], [1, missing], [missing, missing])
        result = replace_missing(col, 0.5)
        expected = coalesce.(col, 0.5)
        @test result !== col && isequal(result, expected)
        @test typeof(result) === typeof(expected)
    end
end

@testset "runoff unit conversion" begin
    @test Q2R(1, 1) ≈ 86.4
    @test R2Q(86.4, 1) ≈ 1
    @test Q2R(10, 180; dt=2) ≈ 0.4
    @test R2Q(0.4, 180; dt=2) ≈ 10
    flows = [1.5, 0.0, 3.0]
    @test R2Q(Q2R(flows, 180; dt=2), 180; dt=2) ≈ flows
    @test isequal(Q2R([1.0, missing, NaN], 3.6; dt=1), [1.0, missing, NaN])
    df = DataFrame(; Q=flows)
    @test (@dplyr df mutate(R=Q2R(Q, 180; dt=2))).R ≈ [0.06, 0.0, 0.12]
end

@testset "which_max and which_min" begin
    x = [NaN, 3.0, NaN, -2.0, 3.0, -2.0, NaN]
    @test (which_max(x), which_min(x)) == (2, 4)
    @test which_min(view(x, 3:6)) == 2
    @test which_max([NaN, -Inf, -Inf]) == 2
    @test which_min([NaN, Inf, Inf]) == 2
    @test which_max([typemax(Int) - 1, typemax(Int)]) == 2
    @test which_max([-0.0, 0.0]) == which_min([0.0, -0.0]) == 1
    @test which_max([missing, NaN, 3, missing, 2]) == 3
    for f in (which_max, which_min), x in (Float64[], [NaN, NaN], [missing, NaN])
        @test f(x) === nothing
    end
end

struct DateFormatProbe <: Dates.AbstractDateToken
    marker::Char
    calls::Vector{Tuple{Dates.Date,Char}}
end

function Dates.format(io::IO, token::DateFormatProbe, date::Dates.Date, ::Dates.DateLocale)
    push!(token.calls, (date, token.marker))
    print(io, token.marker)
end

@testset "date_format" begin
    en = Dates.ENGLISH
    locale = Dates.DateLocale(uppercase.(en.months), en.months_abbr, en.days_of_week, en.days_of_week_abbr)
    for dates in ([Dates.Date(2024, 2, 29)], [Dates.DateTime(2024, 2, 29, 12, 34, 56)])
        for pattern in ("", "yyyy-mm", "yyyy.mm", "yyyy/mm", "U yyyy", "yyyy年mm月dd日", raw"yyyy\ymm\m")
            fmt = Dates.DateFormat(pattern, locale)
            @test (@inferred date_format(dates, fmt)) == Dates.format.(dates, fmt)
            @test (@inferred date_format(dates[1], pattern)) == Dates.format(dates[1], pattern)
        end
        @test date_format(dates[1:0], "yyyy-mm") isa Vector{String}
    end
    @test date_format(Dates.Time(12, 34, 56), "HH:MM:SS") == "12:34:56"
    df = DataFrame(t=[Dates.Date(2024, 2, 29), missing])
    @test isequal(date_format(view(df.t, :), "yyyy.mm"), ["2024.02", missing])
    @test isequal((@dplyr df mutate(label=date_format(t, "yyyy.mm"))).label, ["2024.02", missing])
    let date_format = (dates, _) -> fill(:local, length(dates))
        @test (@dplyr df mutate(label=date_format(t, "yyyy.mm"))).label == [:local, :local]
    end

    calls = Tuple{Dates.Date,Char}[]
    tokens = (DateFormatProbe('a', calls), DateFormatProbe('b', calls))
    fmt = Dates.DateFormat{:probe,typeof(tokens)}(tokens, en)
    d1, d2 = Dates.Date(2024, 2, 29), Dates.Date(2024, 3, 1)
    @test isequal(date_format([d1, missing, d2], fmt), ["ab", missing, "ab"])
    @test calls == [(d1, 'a'), (d1, 'b'), (d2, 'a'), (d2, 'b')]
end

@testset "Dense column broadcasts" begin
    calls = Int[]
    shift(x, n) = (push!(calls, x); x + n)
    delta = 2
    df = DataFrame(x=[1, 2, 3])
    out = @dplyr df mutate(y=shift.(x, !!delta), z=isodd.(y))
    @test calls == df.x
    @test out.y == [3, 4, 5] && out.z == [true, false, true]
    @test out.z isa BitVector

    compare(d) = @dplyr d mutate(lt=isless.(x, y))
    flags = (@inferred compare(DataFrame(x=1:3, y=3:-1:1))).lt
    @test flags isa BitVector && flags == [true, false, false]

    # A callback may widen its result, or change a scalar reference mid-loop.
    widen(x) = x == 1 ? x : missing
    @test isequal((@dplyr df mutate(y=widen.(x))).y, widen.(df.x))
    ref = Ref(10)
    advance(x, n) = (ref[] += 1; x + n)
    @test (@dplyr df mutate(y=advance.(x, !!ref))).y == [11, 13, 15]
    @test isempty((@dplyr df[1:0, :] mutate(y=shift.(x, !!delta))).y)
    @test calls == df.x

    alias = AliasBroadcast()
    @test (@dplyr df mutate(y=alias.(x))).y == reverse(df.x)
    out = @dplyr df mutate(y=alias.(x, 1))
    @test out.y == df.x && out.y !== out.x
    total(x) = (push!(calls, sum(x)); sum(x))
    @test (@dplyr df mutate(y=total(x) + !!delta)).y == fill(8, 3)
    @test calls == [1, 2, 3, 6]
end

using Base.Broadcast: Broadcasted, DefaultArrayStyle

copy_label(x, fmt) = Dates.format(x, fmt)
materialize_label(x, fmt) = Dates.format(x, fmt)

Base.copy(bc::Broadcasted{DefaultArrayStyle{1},A,typeof(copy_label)}) where A =
    fill("copy", length(bc))
Base.materialize(bc::Broadcasted{DefaultArrayStyle{1},Nothing,typeof(materialize_label)}) =
    fill("materialize", length(first(bc.args)))

@testset "Broadcast dispatch with wrapped scalars" begin
    fmt = Dates.DateFormat("yyyy")
    for n in (0, 2, 65)
        df = DataFrame(t=fill(Dates.Date(2001), n))
        out = @dplyr df |> mutate(a=copy_label.(t, !!fmt), b=materialize_label.(t, !!fmt))
        @test out.a == copy_label.(df.t, fmt)
        @test out.b == materialize_label.(df.t, fmt)
    end
end

struct LabelToken end
const LabelFormat = Dates.DateFormat{:label,Tuple{LabelToken}}
# Even built-in tokens can have format-specific IO dispatch.
const StreamFormat = Dates.DateFormat{:stream,Tuple{Dates.DatePart{'y'}}}
Dates.format(io::IO, ::Dates.Date, ::StreamFormat) = print(io, "stream")
Dates.format(::Dates.Date, ::LabelFormat) = "scalar"
Base.Broadcast.broadcasted(::typeof(Dates.format), x::Vector{Dates.DateTime}, ::LabelFormat) =
    fill("column", length(x))

const MonthFormat = Dates.DateFormat{:month,Tuple{Dates.DatePart{'m'}}}
const MonthBroadcast{T,A} = Broadcasted{DefaultArrayStyle{1},A,typeof(Dates.format),
                                        Tuple{Vector{T},Base.RefValue{MonthFormat}}}

# A later method definition must invalidate a previously checked format.
const month_fmt = MonthFormat(Dates.DateFormat("mm").tokens, Dates.ENGLISH)
@test TableAlgebra.column_broadcast(Dates.format, [Dates.Date(2001)], month_fmt) == ["01"]
Base.copy(bc::MonthBroadcast{Dates.Date,Tuple{Base.OneTo{Int}}}) = fill(1, length(bc))
# A custom materializer need not read its wrapped scalar.
Base.Broadcast.broadcasted(::typeof(Dates.format), x::Vector{Dates.DateTime}, ::MonthFormat) =
    MonthBroadcast{Dates.DateTime,Nothing}(Dates.format, (x, Ref{MonthFormat}()), nothing)
Base.materialize(bc::MonthBroadcast{Dates.DateTime,Nothing}) = fill(2, length(first(bc.args)))

const DayFormat = Dates.DateFormat{:day,Tuple{Dates.DatePart{'d'}}}
const DayBroadcast = Broadcasted{DefaultArrayStyle{1},Tuple{Base.OneTo{Int}},typeof(Dates.format),
                                 Tuple{Vector{Dates.Date},Base.RefValue{DayFormat}}}
Base.similar(bc::DayBroadcast, ::Type{String}, dims) = Vector{Any}(undef, length(bc))

@testset "Calendar broadcast dispatch" begin
    for T in (Dates.Date, Dates.DateTime), n in (0, 2, 65)
        df = DataFrame(t=fill(T(2001), n))
        result = @dplyr df mutate(label=Dates.format.(t, !!month_fmt))
        @test result.label == Dates.format.(df.t, month_fmt)
        @test eltype(result.label) === Int
    end
    fmt = DayFormat(Dates.DateFormat("dd").tokens, Dates.ENGLISH)
    dates = [Dates.Date(2001)]
    @test TableAlgebra.column_broadcast(Dates.format, dates, fmt) isa Vector{Any}
end

const ClockFormat = Dates.DateFormat{:clock,typeof(Dates.DateFormat("HH:MM").tokens)}
Base.Broadcast._broadcast_getindex(::Base.RefValue{ClockFormat}, i) = Dates.ISODateFormat

@testset "Calendar argument dispatch in the caller's world" begin
    fmt = ClockFormat(Dates.DateFormat("HH:MM").tokens, Dates.ENGLISH)
    df = DataFrame(t=[Dates.DateTime(2001, 2, 3, 4, 5)])
    function labels()
        result = @dplyr df mutate(label=Dates.format.(t, !!fmt))
        result.label, Dates.format.(df.t, fmt)
    end
    old = Base.get_world_counter()
    @eval Base.Broadcast._broadcast_getindex(r::Base.RefValue{ClockFormat}, i) = r[]
    @test Base.invoke_in_world(old, labels) == (["2001-02-03"], ["2001-02-03"])
    @test Base.invokelatest(labels) == (["04:05"], ["04:05"])
end

@testset "Calendar broadcasts with custom vector dispatch" begin
    # Isolate methods on standard date vectors from the rest of the suite.
    script = """
        using Dates, TableAlgebra
        const fmt = dateformat"yyyy"
        labels(x, f=fmt) = TableAlgebra.column_broadcast(Dates.format, x, f)

        dates = [Date(2001), Date(2002)]
        @assert labels(dates) == ["2001", "2002"]
        const reads = Ref(0)
        const month = dateformat"mm"
        Base.getindex(r::Base.RefValue{typeof(month)}) = (reads[] += 1; getfield(r, :x))
        @assert labels(dates, month) == ["01", "01"]
        @assert reads[] == length(dates)

        Base.Broadcast.broadcastable(x::Vector{Date}) = reverse(x)
        @assert labels(dates) == Dates.format.(dates, fmt) == ["2002", "2001"]

        instants = [DateTime(2001), DateTime(2002)]
        struct CalendarStyle <: Base.Broadcast.BroadcastStyle end
        const style_calls = Ref(0)
        function Base.Broadcast.combine_styles(x::Vector{DateTime}, ::Base.RefValue{typeof(fmt)})
            style_calls[] += 1
            length(x) == 1 ? Base.Broadcast.DefaultArrayStyle{1}() : CalendarStyle()
        end
        Base.Broadcast.broadcasted(::CalendarStyle, ::typeof(Dates.format), x, r) = fill("custom", length(x))
        @assert labels(instants[1:1]) == ["2001"]
        @assert labels(instants) == ["custom", "custom"]
        @assert style_calls[] == 2

        const year2 = dateformat"yy"
        Base.Broadcast.extrude(x::Vector{DateTime}) = reverse(x)
        @assert labels(instants, year2) == Dates.format.(instants, year2) == ["02", "01"]
        """
    @test success(`$(Base.julia_cmd()) --startup-file=no --project=$(dirname(Base.active_project())) -e $script`)
end

@testset "Unary broadcasts and calendar formats" begin
    for n in (0, 1, 64, 65)
        df = DataFrame(x=collect(1:n))
        seen = Int[]
        record(x) = (push!(seen, x); string(x))
        result = @dplyr df |> mutate(y=record.(x))
        @test seen == df.x
        @test result.y == string.(df.x)
        @test eltype(result.y) === String

        values = Union{Missing,Int}[isodd(i) ? missing : i for i in 1:n]
        flags = TableAlgebra.column_broadcast(ismissing, values)
        @test flags isa BitVector && flags == ismissing.(values)
        @test isequal(TableAlgebra.column_broadcast(identity, values), values)
    end

    stream = StreamFormat(Dates.DateFormat("yyyy").tokens, Dates.ENGLISH)
    df = DataFrame(t=[Dates.Date(2001)])
    @test (@dplyr df mutate(label=Dates.format.(t, !!stream))).label == ["stream"]

    en = Dates.ENGLISH
    locale = Dates.DateLocale(uppercase.(en.months), en.months_abbr, en.days_of_week, en.days_of_week_abbr)
    custom = LabelFormat((LabelToken(),), Dates.ENGLISH)
    for T in (Dates.Date, Dates.DateTime)
        df = DataFrame(t=[T(2001, 2, 3), T(2020, 12, 31)])
        @test TableAlgebra.column_broadcast(Dates.format, df.t, custom) == Dates.format.(df.t, custom)
        for pattern in ("yyyy-mm", "yy/m", "d.m.yyyy", "U yyyy", "yyyy年mm月dd日")
            fmt = Dates.DateFormat(pattern, locale)
            result = @dplyr df |> mutate(label=Dates.format.(t, !!fmt))
            @test result.label == Dates.format.(df.t, fmt)
        end
    end
end

@testset "consecutive mutations" begin
    copies = 2048
    df = repeat(DataFrame(g=[1, 2, 1], x=[2, 4, 6], y=[3, 1, 2]), copies)
    original = copy(df)
    out = @dplyr df |> mutate(a=x+y, x=a-y) |> mutate(b=abs(x-a)) |> mutate(c=a+b)
    @test out.c == repeat([8, 6, 10], copies)
    @test all(!Base.mightalias(df[!, k], out[!, k]) for k in propertynames(df))
    @test (@dplyr df |> mutate(a=x+y) |> mutate(b=a*2) |> summarise(s=sum(b))).s == [36 * copies]

    # A callable can change the input even before the first row is evaluated.
    let source = copy(df)
        resolve() = (source.x .= 0; identity)
        got = @dplyr source |> mutate(a=x+y) |> mutate(b=resolve()(x))
        @test got.b == df.x && all(iszero, source.x)
    end
    let source = copy(df), (+) = (a, b) -> (source.y .= 0; a - b)
        got = @dplyr source |> mutate(a=x+y) |> mutate(b=y*2)
        @test got.a == df.x .- df.y && got.b == 2 .* df.y
    end
    fail(x) = (x .= 0; error("stop"))
    @test_throws ErrorException (@dplyr df |> mutate(a=x+y) |> mutate(b=fail(x)))
    @test df == original

    grouped = groupby(df, :g)
    got = @dplyr grouped |> mutate(g=g*0) |> mutate(s=sum(x))
    @test groupcols(got) == [:g] && all(==(12 * copies), parent(got).s)
    tagged = metadata!(copy(df), "source", "obs"; style=:note)
    colmetadata!(tagged, :y, "unit", "m"; style=:note)
    got = @dplyr tagged |> mutate(a=x+y) |> mutate(b=a*2)
    @test metadata(got, "source") == "obs" && colmetadata(got, :y, "unit") == "m"
end

@testset "mutate replaces a column without sharing inputs" begin
    df = DataFrame(x=-4096:4095, y=ones(8192))
    df[!, :alias] = df.x
    out = @dplyr mutate(df, x=x + y)
    @test out == DataFrame(x=df.x .+ df.y, y=df.y, alias=df.x)
    @test all(c -> out[!, c] !== df[!, c], propertynames(df))
    @test (@dplyr mutate(df, x=(x - y) * 2)).x == (df.x .- df.y) .* 2
    @test_throws DomainError @dplyr mutate(df, x=sqrt(x))

    reset!(x) = fill!(x, 0)
    @test all(isone, (@dplyr mutate(df, x=reset!(x) + y)).x)
    @test df.x == -4096:4095

    metadata!(df, "source", "raw"; style=:note)
    colmetadata!(df, :x, "units", "kg"; style=:note)
    measured = @dplyr mutate(df, x=abs(x))
    @test metadata(measured, "source") == "raw"
    @test colmetadata(measured, :x, "units") == "kg"
end

struct FilterRank <: Real
    rank::Int
end

Base.:(==)(x::FilterRank, y::FilterRank) = x.rank == y.rank ? missing : x.rank > y.rank

@testset "external filter bounds" begin
    df = DataFrame(x=[missing, NaN, 1.0, 2.0], id=1:4)
    above(d, limit) = @dplyr d |> filter(x > !!limit)
    @test above(df, 1).id == [4]
    @test above(df, 0.5).id == [3, 4]
    @test isempty(above(df, NaN))
    @test above(df, [0, 0, 0, 2]).id == [3]
    let (>) = (<), limit = 2
        @test (@dplyr df filter(x > !!limit)).id == [3]
    end
end

@testset "column-to-column filters" begin
    k = Int64(1) << 53
    df = DataFrame(id=1:7, g=["a", "b", "a", "b", "a", "b", "a"],
                   x=Union{Missing,Int64}[1, k + 1, 3, missing, 4, 5, 6],
                   y=Union{Missing,Float64}[1, k, 4, 0, NaN, missing, Inf])
    @test (@dplyr df filter(x == y)).id == [1]
    @test (@dplyr df filter(x != y)).id == [2, 3, 7]
    @test (@dplyr df filter(x < y)).id == [3, 7]
    @test (@dplyr df filter(x <= y)).id == [1, 3, 7]
    @test (@dplyr df filter(x > y)).id == [2]
    @test (@dplyr df filter(x >= y)).id == [1, 2]
    @test (@dplyr df filter(y != x)).id == [2, 3, 7]
    @test (@dplyr df filter(y == y)).id == [1, 2, 3, 4, 7]
    @test (@dplyr df filter(x > 9007199254740992.0, y != 0)).id == [2]
    @test (@dplyr df filter(x > 0, y != 0, x < 7)).id == [1, 3, 7]
    let (>) = (x, k) -> x < k
        @test isequal((@dplyr df filter(x > 4, y != 0)).id, [1, 3])
    end
    @test isequal((@dplyr df[1:0, :] filter(x == y)), df[1:0, :])

    floats = DataFrame(x=[0.0, NaN, 2.0], y=[-0.0, 2.0, NaN])
    @test (@dplyr floats filter(x == y)) == floats[1:1, :]
    @test isempty(@dplyr floats filter(x != y))
    @test (@dplyr df filter(y == NaN)).id == Int[]
    let (==) = (x, y) -> x > y
        @test isequal((@dplyr df filter(x == y)).id, [2])
    end
    let (==) = (x, y) -> 1
        @test_throws ArgumentError @dplyr df filter(x == y)
    end
    ranks = DataFrame(x=FilterRank.([1, 2, 3]), y=FilterRank.([1, 3, 2]), id=1:3)
    @test (@dplyr ranks filter(x == y)).id == [3]

    grouped = @dplyr df |> group_by(g; drop=false) |> filter(x != y)
    @test groupcols(grouped) == [:g]
    @test !TableAlgebra.drop_policy(grouped)
    @test parent(grouped).id == [2, 3, 7]
    @test (@dplyr df filter(x != y; by=g)).id == [2, 3, 7]
    let (==) = (x, y) -> false
        first_group(x, y) = ((==) = (x, y) -> false; true)
        (==) = first_group
        @test isequal(parent(@dplyr df |> group_by(g) |> filter(x == y)).id, [1, 3, 7])
    end
end

@testset "unary predicate filters" begin
    df = DataFrame(id=1:7, g=["b", "b", "a", "b", "a", "a", "b"],
                   x=Union{Missing,Float64}[missing, NaN, -Inf, 0.0, 1.0, Inf, NaN])
    @test (@dplyr df filter(ismissing(x))).id == [1]
    @test (@dplyr df filter(!ismissing(x))).id == [2, 3, 4, 5, 6, 7]
    @test (@dplyr df filter(isnan(x))).id == [2, 7]
    @test (@dplyr df filter(!isnan(x))).id == [3, 4, 5, 6]
    @test (@dplyr df filter(isfinite(x))).id == [4, 5]
    @test (@dplyr df filter(!isfinite(x))).id == [2, 3, 6, 7]
    @test (@dplyr df filter(isinf(x))).id == [3, 6]
    @test (@dplyr df filter(!isinf(x))).id == [2, 4, 5, 7]
    @test isempty(@dplyr df[1:0, :] filter(!isnan(x)))
    @test (@dplyr view(df, [6, 1, 5, 2], :) filter(!isnan(x))).id == [6, 5]
    @test (@dplyr df filter(!isnan(x), !isinf(x))).id == [4, 5]
    @test (@dplyr df filter(id > 2, !ismissing(x), isfinite(x))).id == [4, 5]
    @test isempty(@dplyr df[1:0, :] filter(id > 2, !ismissing(x)))
    @test (@dplyr df filter(!isnan(x); by=g)).id == [3, 4, 5, 6]

    seen = Int[]
    record(ids) = (append!(seen, ids); ids .< 5)
    @test (@dplyr df filter(id > 2, record(id), !ismissing(x))).id == [3, 4]
    @test seen == df.id
    @test_throws ArgumentError (@dplyr df filter(id < 0, x .+ 1))

    metadata!(df, "source", "test"; style=:note)
    colmetadata!(df, :x, "units", "kg"; style=:note)
    filtered = @dplyr df filter(id > 0, isfinite(x))
    @test metadata(filtered, "source") == "test"
    @test colmetadata(filtered, :x, "units") == "kg"
    filtered.x[1] = 2.0
    @test df.x[4] == 0.0
    grouped = @dplyr df |> group_by(g; drop=false) |> filter(!isnan(x))
    @test groupcols(grouped) == [:g]
    @test !TableAlgebra.drop_policy(grouped)
    @test parent(grouped).id == [3, 4, 5, 6]
    @test parent(@dplyr df |> group_by(g) |> filter(n() == 3, !isnan(x))).id == [3, 5, 6]

    let isnan = ismissing
        @test (@dplyr df filter(!isnan(x))).id == [2, 3, 4, 5, 6, 7]
        @test (@dplyr df filter(id > 1, isnan(x))).id == Int[]
    end
    let (!) = identity
        @test (@dplyr df filter(!isnan(x))).id == [2, 7]
        @test (@dplyr df filter(id > 1, !isnan(x))).id == [2, 7]
    end
    let ismissing = Base.ismissing
        function rebind(ids)
            ismissing = x -> x === 0.0
            ids .> 1
        end
        @test (@dplyr df filter(rebind(id), ismissing(x))).id == [4]
    end
    text = DataFrame(x=["a", missing, "b"])
    @test (@dplyr text filter(!ismissing(x))).x == ["a", "b"]
    @test (@dplyr text filter(!ismissing(x), x != "a")).x == ["b"]
end

@testset "column expressions" begin
    df = DataFrame(g=["b", "a", "b", "a", "b"], x=[1, 2, 3, 4, missing], y=[10, 20, 30, 40, 50])
    sums = @dplyr mutate(df, total=x + y, twice=x + x)
    @test isequal(sums.total, df.x .+ df.y)
    @test isequal(sums.twice, df.x .+ df.x)
    bound = 1
    allowed = [2, 4]
    @test (@dplyr df filter(!!bound < x <= 4, x in !!allowed)) == df[[2, 4], :]
    @test isequal((@dplyr df filter(x > 3 || ismissing(x))).x, [4, missing])
    @test (@dplyr df filter(startswith(g, "b") && x .< 3)) == df[[1], :]
    @test (@dplyr df filter(false)) == df[1:0, :]
    @test_throws ArgumentError @dplyr df filter(x .+ 1)
    @test_throws ArgumentError @dplyr df filter(!![true])
    @test (@dplyr df |> group_by(g) |> filter(x > sum(skipmissing(x)) / length(collect(skipmissing(x)))) |> ungroup()) ==
        df[[3, 4], :]
    @test (@dplyr df |> filter(g == "a") |> mutate(t=x * y + 1) |> summarize(total=maximum(t) - minimum(t))) ==
        DataFrame(total=[120])
    @test (@dplyr df transmute(label=g, k=2, value=coalesce(x, 0) + y)) ==
        DataFrame(label=df.g, k=fill(2, 5), value=[11, 22, 33, 44, 50])
    t = @dplyr df |> group_by(g) |> transmute(across(starts_with("y"), sum, names="{col}_sum"), shifted=y - x)
    @test groupcols(t) == [:g]
    @test isequal(parent(t), DataFrame(g=df.g, y_sum=[90, 60, 90, 60, 90], shifted=[9, 18, 27, 36, missing]))
    @test (@dplyr df summarize(total=sum(skipmissing(x)) + sum(y))) == DataFrame(total=[160])

    labels = @dplyr df transmute(a=if_else(x > 2, "hi", "lo", "NA"),
                                b=case_when(x > 2 => "hi", x < 2 => "lo", true => "other"))
    @test labels.a == ["lo", "lo", "hi", "hi", "NA"]
    @test labels.b == ["lo", "other", "hi", "hi", "other"]
    text = DataFrame(x=["1.9", "-2.1", "bogus", missing, "9223372036854775808"])
    fixed = @dplyr text transmute(a=as_integer(x), b=as_float(x), c=as_string(replace_missing(a, 0)))
    @test isequal(fixed.a, [1, -3, missing, missing, missing])
    @test isequal(fixed.b[1:4], [1.9, -2.1, missing, missing])
    @test fixed.c == ["1", "-3", "0", "0", "0"]
    @test isequal((@dplyr df transmute(a=missing_if(x, 1))).a, [missing, 2, 3, 4, missing])

    windows = parent(@dplyr df |> group_by(g) |> transmute(l=lag(y), r=lead(y, 1; default=0), bin=ntile(x, 3)))
    @test isequal(windows.l, [missing, missing, 10, 20, 30])
    @test windows.r == [30, 40, 50, 0, 0]
    @test isequal(windows.bin, [1, 1, 2, 2, missing])
    numbered = parent(@dplyr df |> group_by(g) |> transmute(i=row_number(), nr=n(), scaled=y / n()))
    @test numbered.i == [1, 1, 2, 2, 3]
    @test numbered.nr == [3, 2, 3, 2, 3]
    @test numbered.scaled == df.y ./ numbered.nr
    @test (@dplyr df |> group_by(g) |> filter(row_number() == n()) |> ungroup()).y == [40, 50]
    @test (@dplyr df |> group_by(g) |> summarize(doubled=n() * 2)).doubled == [4, 6]
    @test size(@dplyr DataFrame() transmute(i=row_number())) == (0, 1)

    measured = DataFrame(x=[-2., 3.])
    colmetadata!(measured, :x, "units", "kg"; style=:note)
    magnitude = @dplyr mutate(measured, x=abs(x))
    rows = @dplyr mutate(measured, x=n())
    @test colmetadata(magnitude, :x, "units") == "kg"
    @test colmetadata(rows, :x, "units", nothing) === nothing
    @test measured.x == [-2., 3.]
end
