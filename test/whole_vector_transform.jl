using Test, DataFrames, TableAlgebra

using TableAlgebra: ColumnCall, ColumnInput, ColumnOperand, ColumnProgram, Mutation,
                    transform_column!, transform_program!

function whole_vector_mutation(f; inputs=[:x], name=:y)
    root = ColumnCall(f, ColumnOperand[ColumnInput(i) for i in eachindex(inputs)], false)
    Mutation(name, inputs, ColumnProgram(root, nothing), false)
end

@testset "Whole-column mutation" begin
    for value in ([4, 5, 6], trues(3))
        df = DataFrame(x=[1, 2, 3], other=trues(3))
        calls = Ref(0)
        m = whole_vector_mutation(x -> (calls[] += 1; x[1] += 1; value))
        @test transform_program!(df, m)
        @test calls[] == 1 && df.x == [2, 2, 3] && df.y === value
    end

    for f in (identity, x -> view(x, :), x -> 9, x -> Ref(x), x -> fill(9), x -> 4:6,
              x -> [1], x -> (; x), x -> error("callback failed"))
        for name in (:x, :y)
            df = DataFrame(x=[1, 2, 3])
            ref = copy(df)
            source, refsource = df.x, ref.x
            calls = Ref(0)
            m = whole_vector_mutation(x -> (calls[] += 1; f(x)); name)
            expected = try
                transform!(ref, m.inputs => f => name; threads=false)
            catch err
                err
            end
            if expected isa Exception
                @test_throws typeof(expected) transform_column!(df, m)
                @test df.x === source && names(df) == ["x"]
            else
                @test isequal(transform_column!(df, m), expected)
                actual, reference = df[!, name], ref[!, name]
                @test typeof(actual) === typeof(reference)
                @test (actual === source) == (reference === refsource)
                @test (parent(actual) === source) == (parent(reference) === refsource)
            end
            @test calls[] == 1
        end
    end

    for inputs in ([:x, :x], [:x, :z])
        x = [1, 2, 3]
        df = DataFrame(; x, z=x, copycols=false)
        m = whole_vector_mutation((a, b) -> (@test a === b; a); inputs)
        @test transform_program!(df, m)
        @test df.y == x && df.y !== x && df.x === df.z === x
    end

    for x in (Int[], trues(3), view([1, 2, 3], :))
        df = DataFrame(; x, copycols=false)
        calls = Ref(0)
        m = whole_vector_mutation(x -> (calls[] += 1; copy(x)))
        @test !transform_program!(df, m) && calls[] == 0
        @test transform_column!(df, m).y == x && calls[] == 1
    end

    df = DataFrame(x=[1, 2, 3])
    metadata!(df, "keep", 1; style=:note)
    metadata!(df, "drop", 2)
    m = whole_vector_mutation(reverse; name=:x)
    @test transform_program!(df, m)
    @test collect(metadatakeys(df)) == ["keep"] && metadata(df, "keep") == 1
    colmetadata!(df, :x, "keep", 3; style=:note)
    colmetadata!(df, :x, "drop", 4)
    @test !transform_program!(df, m)
    @test transform_column!(df, m).x == [1, 2, 3]
    @test collect(colmetadatakeys(df, :x)) == ["keep"] && colmetadata(df, :x, "keep") == 3
end

struct UntouchedTraceColumn <: AbstractVector{Int}
    values::Vector{Int}
    seen::Vector{Symbol}
end
Base.size(x::UntouchedTraceColumn) = size(x.values)
Base.getindex(x::UntouchedTraceColumn, i::Int) = x.values[i]
Base.firstindex(x::UntouchedTraceColumn) = (push!(x.seen, :validate); firstindex(x.values))
Base.copy(x::UntouchedTraceColumn) = UntouchedTraceColumn(copy(x.values), x.seen)

@testset "Whole-column callback order" begin
    seen = Symbol[]
    df = DataFrame(x=[1, 2], untouched=UntouchedTraceColumn([3, 4], seen); copycols=false)
    record(x, marker) = (push!(seen, marker); reverse(x))
    empty!(seen)
    ref = transform!(DataFrame(df), :x => (x -> record(x, :callback)) => :y; threads=false)
    expected = copy(seen)
    empty!(seen)
    actual = @dplyr df mutate(y = record(x, :callback))
    @test seen == expected == [:validate, :validate, :callback]
    @test actual == ref
end
