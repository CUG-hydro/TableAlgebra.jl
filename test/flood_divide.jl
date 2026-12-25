module FloodDivideTests

using Test, DataFrames, Dates
include("../src/Hydrology/Hydrology.jl")

@testset "Flood division" begin
    time = [DateTime(2024, 1, day, hour) for (day, hour) in
            ((1, 0), (1, 1), (1, 2), (1, 3), (5, 0), (5, 1), (5, 2), (5, 3))]
    d = DataFrame(; time, Q_obs=[0., 120., 140., 0., 0., 150., 180., 0.],
                  P=[0., 2., 0., 0., 0., 1., 0., 0.])

    data, info = flood_divide(d, "test"; extend=1)
    @test data.time == time[1:4]
    @test data.group == fill(1, 4) && data.group_name == fill("2024.01.01", 4)
    @test only(info.date_beg) == time[1] && only(info.date_end) == time[4]
    @test only(info.Q_max) == 140
    @test only(info.days) ≈ 3 / 24
    @test only(info.label_days) == "0.1 days"

    all_data, all_info = flood_divide(select(d, Not(:P)), "test"; extend=1)
    @test all_info.group == [1, 2]
    @test all_data.time == time
    @test all_data.group == repeat(1:2; inner=4)

    quiet = filter(:Q_obs => iszero, d)
    empty_data, empty_info = flood_divide(quiet, "test"; extend=1)
    @test isempty(empty_data) && isempty(empty_info)
    @test names(empty_data) == names(data)
    @test names(empty_info) == names(info)
    @test_throws ArgumentError FilterData_events(data, info)
end

end
