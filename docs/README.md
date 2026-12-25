# Build the documentation

Use Julia 1.13 and [Quarto](https://quarto.org/docs/get-started/) 1.11.10 to match CI. Put `quarto` on `PATH` or set `QUARTO_PATH` to the executable. The native Julia engine does not need Python or Jupyter; Quarto sets up its own notebook runner on the first build.

From the repository root:

```sh
julia --startup-file=no --project=docs -e 'using Pkg; Pkg.instantiate()'
julia --startup-file=no --project=docs docs/make.jl
```

The `docs` environment uses the local TableAlgebra checkout and pins the required DataFrames fork. The build follows the [DocumenterQuarto template](https://github.com/jdc-pub/DocumenterQuarto.jl): it uses `Quarto.render` to build a book and `DocumenterQuarto.doc` to render the `@dplyr` docstring. Open `docs/src/_book/index.html` when the build finishes.

## Publish to GitHub Pages

In the repository's **Settings → Pages → Build and deployment**, set **Source** to **GitHub Actions** before the first deployment. The Docs workflow builds the book on pull requests, pushes to `main`, and manual runs. Only pushes to `main` and manual runs from `main` publish the [documentation site](https://cug-hydro.github.io/TableAlgebra.jl/).
