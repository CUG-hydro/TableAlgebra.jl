#!/bin/sh
set -eu

cd "$(dirname "$0")/.."
# Render the README and manuscript SVGs together from the same samples.
PAPER_FIGURES=1 arf --vanilla -f bench/Figures/plot_verbs.R
typst compile paper/Figures.typ paper/Figures.pdf
