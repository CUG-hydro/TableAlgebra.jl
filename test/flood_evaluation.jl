module FloodEvaluationTests

using Test, DataFrames, Dates
include("../src/Hydrology/Hydrology.jl")

@testset "melt_list" begin
    a, b = DataFrame(x=[1, 2]), DataFrame(x=[3])
    @test melt_list([a, b]; by=:group) == DataFrame(group=[1, 1, 2], x=[1, 2, 3])
    @test melt_list((first=a, second=b); by=:type) ==
        DataFrame(type=[:first, :first, :second], x=[1, 2, 3])
    @test melt_list([a, a]) == DataFrame(I=[1, 1, 2, 2], x=[1, 2, 1, 2])
    @test names(a) == names(b) == ["x"]
    @test melt_list(DataFrame[]) == DataFrame(I=Int[])
    @test melt_list((;)) == DataFrame(I=Symbol[])
end

@testset "flood evaluation thresholds" begin
    peak = eval_Qmax(Float32[80, 100], Float32[80, 105])
    @test peak isa DataFrame
    @test Tuple(only(peak)) == (100, 105, 5, 5, true)
    @test Tuple(only(eval_Qmax([0.0, 100], [0.0, 79]))) == (100, 79, -21, 20, false)
    @test_throws MethodError eval_Qmax(Float32[80, 100], [80.0, 105])
    @test eltype(peak.passed) == Bool

    obs, sim = [NaN, 10, 10, 0], [20.0, 7, 9, 1]
    @test Tuple(only(eval_Qmax(obs, sim; at_obs_peak=true))) == (10, 7, -3, 2, false)
    row = only(eval_Qmax(obs, [20, NaN, 9, 1]; at_obs_peak=true))
    @test row.obs == 10 && isnan(row.sim) && ismissing(row.passed)
    @test_throws MethodError eval_Qmax(obs, [20, missing, 9, 1])

    # 保留原始位置；并列洪峰取第一项。观测峰位为 3 时只允许偏差 1。
    timing = eval_Qtime([NaN, NaN, 9, 9, 0], [0.0, 0, 0, 0, 9])
    @test Tuple(only(timing)) == (3, 5, 2, 1, false)
    @test eltype(timing.obs) <: Integer && eltype(timing.sim) <: Integer
    @test Tuple(only(eval_Qtime([0.0, 0, 0, 9], [9.0, 0, 0, 0]))) == (4, 1, -3, 3, true)
    @test Tuple(only(eval_Qtime([zeros(11); 9], [zeros(7); 9; zeros(4)]))) == (12, 8, -4, 3, false)

    for (obs, sim, permit, passed) in ((10, 13, 3, true), (25, 31, 5, false), (150, 130, 20, true))
        row = only(eval_Runoff([obs, NaN], [sim, NaN]; area=86.4))
        @test [row.obs, row.sim, row.err, row.err_permit] ≈ [obs, sim, sim - obs, permit]
        @test row.passed === passed
    end
    long = _flood_evaluate([1.0, 2], [1.0, 3]; area=86.4)
    @test long isa DataFrame && long.type == [:Qmax, :Qtime, :R]
    @test long.obs ≈ [2, 2, 3] && long.sim ≈ [3, 2, 4]
end

@testset "flood evaluation windows" begin
    dates = Date(2024, 1, 1):Day(1):Date(2024, 1, 9)
    time = dates[[4, 2, 6, 3, 2, 1, 5, 7]]
    obs = [20., NaN, 12., 20., 5., 1., NaN, 30.]
    sim = [22., 8., 10., NaN, 7., 1., 23., 33.]
    info = DataFrame(group=[90, 4, 70, 20], group_name=["zeta", "empty", "alpha", "zeta"],
        date_beg=dates[[3, 8, 2, 1]], date_end=dates[[6, 9, 4, 2]])
    got = flood_evaluate(obs, sim, time, info; area=86.4)
    @test isequal(got, flood_evaluate(obs, sim, time, select(info, Not(:group)); area=86.4))
    @test info.group == [90, 4, 70, 20]

    # R 按窗口顺序分组；重叠窗口各自计入相同观测，空窗不占编号。
    @test got isa DataFrame
    @test names(got) == ["group", "group_name", "type", "obs", "sim", "err", "err_permit", "passed"]
    @test got.group == repeat(1:3; inner=3)
    @test got.group_name == repeat(["zeta", "alpha", "zeta"]; inner=3)
    @test got.type == repeat([:Qmax, :Qtime, :R], 3)

    metric(table, name) = table[table.type .== name, :]
    Qmax = metric(got, :Qmax)
    Qtime = metric(got, :Qtime)
    R = metric(got, :R)
    @test Qmax.obs == [20, 20, 5] && Qmax.sim == [23, 22, 8]
    @test Qmax.passed == [false, true, false]
    aligned = flood_evaluate(obs, sim, time, info; area=86.4, at_obs_peak=true)
    @test metric(aligned, :Qmax).obs == Qmax.obs
    @test metric(aligned, :Qmax).sim == [22, 22, 7]
    @test metric(aligned, :Qtime) == Qtime
    @test eltype(Qtime.obs) === Float64
    @test Qtime.obs == [1, 1, 2] && Qtime.sim == [4, 1, 1]
    @test R.obs ≈ [52, 45, 6] && R.sim ≈ [55, 37, 16]
    @test R.passed == [true, true, false]
    @test metric(flood_evaluate(obs, sim, time, info), :R).obs ≈ R.obs .* (86.4 / 322)

    @test only(GOF(Qmax.obs, Qmax.sim).pvalue) ≈ 0.0379775676879128
    @test only(GOF(Qtime.obs, Qtime.sim).NSE) ≈ -14
    @test only(GOF(R.obs, R.sim).MAE) ≈ 7
    fit = only(GOF(obs, sim))
    @test fit.n_sim == 5 && fit.Bias == 1
    @test fit.NSE ≈ 0.961482024944974

    hourly = flood_evaluate(obs, sim, time, info; area=86.4, dt=1)
    @test metric(hourly, :R).obs ≈ R.obs ./ 24
    @test isempty(flood_evaluate(obs, sim, time, info[2:2, :]))
    @test isempty(flood_evaluate(obs, sim, time, info[1:0, :]))
end

@testset "flood evaluation without peaks" begin
    obs, absent = [2., 1.], [NaN, NaN]
    peak = only(eval_Qmax(obs, absent))
    @test isnan(peak.sim) && ismissing(peak.passed)
    peak = only(eval_Qmax(absent, obs))
    @test isnan(peak.obs) && ismissing(peak.passed)
    @test Tuple(only(eval_Runoff(absent, absent; area=322))) == (0, 0, 0, 3, true)
end

@testset "flood GOF" begin
    fit = GOF([2, 4, 6, missing, 3, Inf], Float32[6, 12, 18, 9, NaN, 7])
    @test names(fit) == ["R", "pvalue", "R2", "NSE", "KGE", "ubRMSE", "RMSE", "MAE", "Bias", "Bias_perc", "n_sim"]
    row = only(fit)
    @test row.n_sim === 3
    @test row.R ≈ 1
    @test row.pvalue ≈ 0 atol=1e-7
    @test row.NSE ≈ -27 && row.Bias_perc ≈ 2
    # hydroTools::GOF 对 KGE 使用 (sim, obs)，而误差和 NSE 仍使用 (obs, sim)。
    @test row.KGE ≈ 1 - sqrt(8 / 9)
    @test row.MAE ≈ 8 && row.RMSE ≈ sqrt(224 / 3)
    @test all(ismissing, only(GOF([missing, 1, Inf], [1, NaN, Inf])))
    pair = only(GOF([2, 4], [6, 12]))
    @test ismissing(pair.R) && ismissing(pair.pvalue) && pair.KGE ≈ row.KGE
    @test_throws DimensionMismatch GOF([1, 2], [1])
end

end

