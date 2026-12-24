"""
    date_format(date, format)
    date_format(dates::AbstractVector, format)

Format a date, time, or column of dates using a pattern string or `Dates.DateFormat`.
Missing values are preserved. Patterns with the same token types share compiled code.
"""
date_format(dates, pattern::AbstractString) = date_format(dates, Dates.DateFormat(pattern))

# Compile the renderer by token types, not by the literal pattern in DateFormat.
Base.@nospecializeinfer @noinline function date_format(dates, @nospecialize(fmt::Dates.DateFormat))
    _date_format(dates, fmt.tokens, fmt.locale)
end

function _date_format(dates::AbstractVector, tokens, locale)
    map(date -> _date_format(date, tokens, locale), dates)
end

_date_format(::Missing, tokens, locale) = missing

function _date_format(date::Dates.TimeType, tokens::Tuple, locale::Dates.DateLocale)
    io = IOBuffer(sizehint=12)
    for token in tokens
        Dates.format(io, token, date, locale)
    end
    String(take!(io))
end
