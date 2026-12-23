# Return lexical ranks so the native group order matches Julia's.
function string_ranks(v::AbstractVector{T}, codes=Vector{Int64}(undef, length(v))) where T
    if issorted(v)
        levels = T[]
        for (i, s) in enumerate(v)
            (isempty(levels) || !isequal(s, last(levels))) && push!(levels, s)
            codes[i] = length(levels)
        end
        return codes, levels
    end

    runs = has_key_runs(v)
    if v isa Vector{String} && length(v) >= 16384 && !runs
        backend = BACKEND[]
        if backend !== nothing
            return getfield(backend, :ranks)(v, codes)::Tuple{Vector{Int64},Vector{String}}
        end
    end
    rank_keys!(codes, v, eachindex(v), nothing, runs; pack_levels=T === String)
end

# Sample adjacent pairs across the column to keep random keys on the hash-only path.
function has_key_runs(v)
    stride = length(v) ÷ 8
    stride >= 8 || return false
    start = firstindex(v)
    repeats = 0
    for i in start:stride:(start + 7stride)
        repeats += v[i] === v[i + 1]
    end
    repeats >= 4
end

# Hash keys before sorting the distinct levels; then remap integers only.
function rank_keys!(codes, v::AbstractVector{T}, rows, maxlevels=nothing, reuse_runs=false; pack_levels=false) where T
    ids = Dict{T,Int64}()
    prev, id = nothing, 0
    for i in rows
        s = v[i]
        if !reuse_runs || id == 0 || s !== prev
            id = get!(ids, s, length(ids) + 1)
            !isnothing(maxlevels) && length(ids) > maxlevels && return nothing
            prev = s
        end
        codes[i] = id
    end
    rank = Vector{Int64}(undef, length(ids))
    levels = pack_levels ? packed_levels!(rank, ids) : nothing
    if isnothing(levels)
        levels = sort!(collect(keys(ids)))
        for (i, s) in enumerate(levels)
            rank[ids[s]] = i
        end
    end
    for i in rows
        codes[i] = rank[codes[i]]
    end
    codes, levels
end

# Sort the distinct keys as integers, carrying their IDs to avoid a second hash lookup.
function packed_levels!(rank, ids::Dict{String,Int64})
    n = length(ids)
    id_mask = 0x0fffffff
    1024 <= n <= id_mask && all(s -> ncodeunits(s) <= 12, keys(ids)) || return nothing

    levels = Vector{String}(undef, n)
    order = Vector{UInt128}(undef, n)
    @inbounds for (s, id) in ids
        levels[id] = s
        w = ncodeunits(s)
        # 12 big-endian bytes, then length (distinguishes trailing NULs), then ID.
        key = (UInt128(w) << 28) | UInt128(id)
        for j in 1:w
            key |= UInt128(codeunit(s, j)) << (128 - 8j)
        end
        order[id] = key
    end
    sort!(order)
    sorted = similar(levels)
    @inbounds for (i, key) in enumerate(order)
        id = Int(key & id_mask)
        rank[id] = i
        sorted[i] = levels[id]
    end
    sorted
end

struct GroupKey{T} <: AbstractVector{T}
    codes::Vector{Int64}
    levels::Vector{T}
end

Base.size(v::GroupKey) = size(v.codes)
Base.IndexStyle(::Type{<:GroupKey}) = IndexLinear()
Base.getindex(v::GroupKey, i::Int) = v.levels[v.codes[i]]
string_ranks(v::GroupKey) = v.codes, v.levels

"""
    group_key(v)

Encode a string column once for repeated `@dplyr` groupings. The returned
read-only vector is independent of subsequent changes to `v`. Store it in
an existing DataFrame with `df[!, :site] = group_key(df[!, :site])`.
"""
group_key(v::Union{AbstractVector{String},AbstractVector{Union{String,Missing}}}) =
    GroupKey(string_ranks(v)...)

plain_string(v) = Base.nonmissingtype(eltype(v)) === String && !(v isa GroupKey)
