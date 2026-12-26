module TableAlgebra

using DataFrames: AbstractDataFrame, DataFrame, Not, groupby, groupindices, nrow, select!, transform!
using Dates: Dates, Date, DateTime, Period
using PrecompileTools: @compile_workload

export @dplyr, date_format, group_key, replace_missing, which_max, which_min
export Q2R, R2Q, melt_list

# 原生后端（TidyPolars）在加载时注册；缺省时使用 Julia 执行器。
const BACKEND = Ref{Any}(nothing)
native_ready() = BACKEND[] !== nothing
post_ready() = (backend = BACKEND[]; backend !== nothing && getfield(backend, :post_ready)())

# Field order and opcodes are shared with TidyPolars/native/src/lib.rs.
struct Step
    op::UInt32
    column::UInt32
    value::UInt64

    Step(op::Integer, column::Integer=0, value::UInt64=UInt64(0)) = new(op, column, value)
end

Step(op::Integer, column::Integer, value::Union{Signed,Bool}) = Step(op, column, reinterpret(UInt64, Int64(value)))
Step(op::Integer, column::Integer, value::Float64) = Step(op, column, reinterpret(UInt64, value))

step_int(s::Step) = reinterpret(Int64, s.value)
step_float(s::Step) = reinterpret(Float64, s.value)


include("core/plan.jl")
include("expressions.jl")
include("helpers.jl")
include("Dates.jl")
include("mutate.jl")
include("grouped_mutate.jl")
include("core/table.jl")
include("grouped_expression.jl")
include("select.jl")
include("across.jl")
include("count.jl")
include("order.jl")
include("distinct.jl")
include("combine.jl")
include("slice.jl")
include("pivot.jl")
include("rows_columns.jl")
include("text_columns.jl")
include("inspect.jl")
include("nest.jl")
include("Hydrology/base.jl")
include("Hydrology/melt_list.jl")
include("Hydrology/Hydrology.jl")

include("core/keys.jl")
include("precompile.jl")

end
