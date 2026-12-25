"""
    Q2R(Q, area; dt=24)

Convert discharge `Q` (m³/s) to runoff depth (mm) over `dt` hours for a
catchment of `area` km². Accepts scalars and arrays, elementwise.
"""
Q2R(Q, area; dt=24) = Q .* (3.6 * dt / area)

"""
    R2Q(R, area; dt=24)

Convert runoff depth `R` (mm) over `dt` hours to mean discharge (m³/s) for a
catchment of `area` km². Accepts scalars and arrays, elementwise.
"""
R2Q(R, area; dt=24) = R .* (area / (3.6 * dt))
