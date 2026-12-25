using DataFrames: AbstractDataFrame, select!

"""
    melt_list(list::AbstractVector{<:AbstractDataFrame}; by=:I)
    melt_list(list::NamedTuple; by=:I)

Stack tables in input order and put the source column `by` first.
Use one-based positions for a vector and field names for a named tuple.
The input tables are not modified.
"""
function melt_list(list::AbstractVector{<:AbstractDataFrame}; by::Union{Symbol,AbstractString}=:I)
    select!(reduce(vcat, list; source=by), by, :)
end

function melt_list(list::NamedTuple; by::Union{Symbol,AbstractString}=:I)
    tables = AbstractDataFrame[values(list)...]
    labels = Symbol[keys(list)...]
    select!(reduce(vcat, tables; source=by => labels), by, :)
end

rbindlist(list::AbstractVector{<:AbstractDataFrame}) = reduce(vcat, list)
