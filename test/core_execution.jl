@testset "Compact grouped mutations" begin
    (; Mutation, _mutate!, mutate_tail, write_column!) = TableAlgebra
    d = DataFrame(k=["é", "a", "é", "a"], j=["x", "y", "x", "x"], x=[5, 2, 8, 1])
    keys = [:k, :j]
    plans = mutate_tail(keys, [:(filter(y > 0)), :(summarise(total=sum(y), rows=n()))])
    seen = Int[]
    record(x) = (push!(seen, x); abs2(x))
    center(x) = x .- minimum(x)
    ops = [Mutation(:square, [:x], record, true), Mutation(:delta, [:x], center, false),
           Mutation(:y, [:square, :delta], (+), true)]
    out = _mutate!(copy(d), keys, ops, plans)
    @test out == DataFrame(k=["a", "a", "é"], j=["x", "y", "x"],
                          total=[1, 4, 92], rows=UInt32[1, 1, 2])
    @test seen == [5, 8, 2, 1]
    @test propertynames(d) == [:k, :j, :x]

    for k in (["é", "ñ", "é", "ñ"], fill("long-key", 4))
        d.k = k
        expected = combine(groupby(d, keys; sort=true), :x => (x -> sum(abs2, x)) => :total, nrow => :rows)
        @test _mutate!(copy(d), keys, [Mutation(:y, [:x], abs2, true)], plans) == expected
    end
    d.x = string.(d.x)
    @test _mutate!(copy(d), keys, [Mutation(:y, [:x], ncodeunits, true)], plans).total == [3, 1]

    empty = DataFrame(k=String[], x=Int[])
    write_column!(empty, groupby(empty, :k), Mutation(:y, [:x], abs2, true), empty.x)
    @test isempty(empty.y)
    labels = DataFrame(k=[1, 1], x=[2, 3])
    write_column!(labels, groupby(labels, :k), Mutation(:y, [:x], string, true), labels.x)
    @test labels.y == ["2", "3"]
    short(x) = [first(x)]
    d = DataFrame(k=[1, 1], x=[2, 3])
    @test_throws ArgumentError write_column!(d, groupby(d, :k), Mutation(:y, [:x], short, false), d.x)
end

@testset "Post-summary bound encoding" begin
    (; plan, append_order!, bind_post, post_supported, bind_ranks, rank_filter, filter_steps,
       run_bound_post, Step, step_int, step_float) = TableAlgebra
    d = DataFrame(k=["c", missing, "a", "c"], x=[2., 4., 5., 6.])
    p = plan(:(filter(x > 0); group_by(k); summarise(s=sum(x), rows=n())))
    push!(p.steps, Step(18, 0, 0), Step(18, 1, 0))
    @test append_order!(p, [:k, :(desc(s))])
    original = copy(p.steps)
    bind(key, value) = bind_post(p, ((5, key), (6, value)))
    bound, ranked = bind(SubString("xb", 2), Float32(3))
    @test p.steps == original
    @test post_supported(d, bound, ranked)
    @test bound.steps[6].op == 24 && step_float(bound.steps[6]) === 3.0
    encoded = bind_ranks(d, bound, ranked)
    @test isequal(encoded.k, d.k) && !(d.k isa TableAlgebra.GroupKey)
    # The absent cutoff still selects "c"; missing keys never match.
    @test findall(filter_steps(DataFrame(k=encoded.k.codes), [:k], bound.steps[5:6])) == [1, 4]

    integer, ranked = bind("b", Int32(3))
    @test post_supported(d, integer, ranked)
    @test integer.steps[6].op == 18 && step_int(integer.steps[6]) == 3
    @test !post_supported(d, bind(true, 3)...)
    @test isnothing(bind("b", big(3)))
    @test isnothing(bind("b", typemax(UInt64)))
    @test !post_supported(select(d, :k), integer, ranked)
    @test !post_supported(DataFrame(k=d.k, x=Int.(d.x)), bind("b", 3.0)...)

    @test append_order!(integer, [:(desc(k))])
    @test !post_supported(d, integer, ranked)
    @test isnothing(run_bound_post(d, p, false, (5, "b")))  # Julia does not compare ranks as labels.

    for (op, cmp) in zip(18:23, (>, >=, <, <=, ==, !=))
        for cutoff in ("b", "c")
            levels = ["a", "c"]
            s = rank_filter(Step(op), levels, cutoff)
            @test findall(filter_steps(DataFrame(k=[1, 2]), [:k], [s])) == findall(cmp.(levels, cutoff))
        end
    end
end

@testset "Fused planner boundaries" begin
    (; can_fuse, mutate_tail, post_query, query_calls) = TableAlgebra
    prefix = query_calls(:(filter(x > 0); group_by(k); summarise(s=sum(x))))
    @test can_fuse(prefix)
    @test !can_fuse(query_calls(:(group_by(k); filter(x > 0); summarise(s=sum(x)))))
    @test can_fuse(query_calls(:(group_by(k); mutate(y=abs.(x)); filter(y > 0); summarise(s=sum(y)))))
    @test !can_fuse(query_calls(:(group_by(k); summarise(n=n_distinct(x)))))
    @test isnothing(post_query(:input, [prefix; :(filter(s > 1))], 1))
    @test isnothing(post_query(:input, [prefix; :(arrange(missing_column))], 1))
    calls = [prefix; :(filter(s >= !!cutoff)); :(arrange(desc(s))); :(filter(s < !!limit))]
    @test last(post_query(:input, calls, 1)) == 6

    tail = [:(summarise(s=sum(k)))]
    @test isnothing(mutate_tail([:k], copy(tail)).compact)
    @test mutate_tail(Symbol[], tail).full.inputs == [:k]
end

@testset "Grouped table boundaries" begin
    d = DataFrame(k=["a", missing, "b", "a"], x=[1, 99, 2, 3])
    groups = groupby(d, :k; skipmissing=true, sort=true)[[2]]
    @test (@dplyr groups |> ungroup()) == d[[3], :]
    @test (@dplyr groups |> summarise(total=sum(x))) == DataFrame(k=["b"], total=[2])
    @test (@dplyr groups |> group_by() |> summarise(total=sum(x))) == DataFrame(total=[2])
    @test (@dplyr d |> mutate(y=x + 1; by=nothing)).y == [2, 100, 3, 4]

    (; plan, table_summary) = TableAlgebra
    p = plan(:(summarise(total=sum(x))))
    @test table_summary(d, p) == DataFrame(total=[105])
    @test isequal(table_summary(groupby(d, :k), p), DataFrame(k=["a", "b", missing], total=[4, 2, 99]))
    @test_throws ArgumentError table_summary(groups, plan(:(summarise(k=n()))))
    @test_throws ArgumentError (@dplyr groups |> summarise(total=sum(x), by=k))
    @test_throws ArgumentError macroexpand(@__MODULE__, :(@dplyr d |> tally(k)))
    @test_throws ArgumentError macroexpand(@__MODULE__, :(@dplyr d |> tally(extra=true)))
    @test_throws ArgumentError macroexpand(@__MODULE__, :(@dplyr d |> count(k; wt=1)))
end
