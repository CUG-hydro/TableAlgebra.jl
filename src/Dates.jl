"""
    date_format(date, format)
    date_format(dates::AbstractVector, format)

Format a date, time, or column of dates using a pattern string or `Dates.DateFormat`.
Missing values are preserved.
"""
date_format(dates, pattern::AbstractString) = date_format(dates, Dates.DateFormat(pattern))

# Store tokens once so the column loop is independent of the pattern's layout.
struct DateRenderer <: Function
    tokens::Vector{Any}
    locale::Dates.DateLocale
end

Base.@nospecializeinfer @noinline function date_format(dates, @nospecialize(fmt::Dates.DateFormat))
    tokens = Any[]
    for token in fmt.tokens
        push!(tokens, token)
    end
    DateRenderer(tokens, fmt.locale)(dates)
end

(render::DateRenderer)(dates::AbstractVector) = map(render, dates)
(::DateRenderer)(::Missing) = missing

function (render::DateRenderer)(date::Dates.TimeType)
    io = IOBuffer(sizehint=12)
    for token in render.tokens
        render_date_token(io, token, date, render.locale)
    end
    String(take!(io))
end

@noinline render_date_token(io, token, date, locale) = Dates.format(io, token, date, locale)
