# Build the documentation

Use Julia 1.11 or newer and [Quarto](https://quarto.org/docs/get-started/) 1.7 or newer. Put `quarto` on `PATH` or set `QUARTO_PATH` to the executable. The native Julia engine does not need Python or Jupyter; Quarto sets up its own notebook runner on the first build.

From the repository root:

```sh
julia --project=docs -e 'using Pkg; Pkg.instantiate()'
julia --project=docs docs/make.jl
```

The `docs` environment uses the local TableAlgebra checkout and pins the required DataFrames fork. The build follows the [DocumenterQuarto template](https://github.com/jdc-pub/DocumenterQuarto.jl): it uses `Quarto.render` to build a book and `DocumenterQuarto.doc` to render the `@dplyr` docstring. Open `docs/src/_book/index.html` when the build finishes. Nothing is deployed.
