# From the repository root: arf --vanilla -f bench/Figures/plot_verbs.R
# Set PAPER_FIGURES=1 to also write the copy used by Figures.typ.
library(ggplot2)
library(xml2)

args <- commandArgs(trailingOnly = TRUE)
figures <- "--figures" %in% args || Sys.getenv("PAPER_FIGURES") == "1"
colours <- c("R dplyr" = "#2169AE", "DataFramesMeta.jl" = "#A86D00",
             "TidierData.jl" = "#CB3C33", "TidyPolars" = "#7B8187",
             "TableAlgebra.jl" = "#8346B5", "dplyr-rs" = "#00785E")
phases <- c("First execution", "Repeated execution")

# Embed vector symbols so the data and legend use identical, scalable icons.
add_symbols <- function(defs) {
  r <- xml_root(read_xml(file.path(R.home("doc"), "html", "Rlogo.svg")))
  xml_name(r) <- "symbol"
  xml_attr(r, "id") <- "r-logo"
  for (attr in c("width", "height", "preserveAspectRatio")) xml_attr(r, attr) <- NULL

  # svglite's path rule overrides the logo's fill presentation attributes.
  for (path in xml_find_all(r, "./d1:path", xml_ns(r))) {
    xml_attr(path, "style") <- paste0("fill:", xml_attr(path, "fill"), ";stroke:none")
    xml_attr(path, "fill") <- NULL
  }
  xml_add_child(r, "desc", paste(
    "R logo © 2015–2016 The R Foundation, CC BY-SA 4.0",
    "(https://creativecommons.org/licenses/by-sa/4.0/)."
  ))
  xml_add_child(defs, r)

  dots <- sprintf("M%sa5 5 0 1 0 10 0a5 5 0 1 0 -10 0", c("7 5.5", "1 16", "13 16"))
  julia <- read_xml(
    '<symbol xmlns="http://www.w3.org/2000/svg" id="julia-dots" viewBox="0 0 24 22"/>'
  )
  xml_add_child(
    julia, "path", style = "fill:inherit;stroke:none", d = paste(dots, collapse = " ")
  )
  xml_add_child(defs, julia)

  rust <- xml_root(read_xml("bench/assets/rust-logo.svg"))
  xml_name(rust) <- "symbol"
  xml_attr(rust, "id") <- "rust"
  xml_attr(rust, "color") <- colours[["dplyr-rs"]]
  xml_add_child(defs, rust)
}

write_plot <- function(figure, n_tasks) {
  svg <- svglite::stringSVG(print(figure), width = 13, height = 8.3, bg = "white")
  doc <- read_xml(as.character(svg))
  ns <- xml_ns(doc)
  defs <- xml_find_first(doc, ".//d1:defs", ns)
  stopifnot(!inherits(defs, "xml_missing"))
  add_symbols(defs)

  for (engine in names(colours)) {
    colour <- colours[[engine]]
    size <- if (engine == "TableAlgebra.jl") 11 else 8.5
    symbol <- switch(engine, "R dplyr" = "#r-logo", "dplyr-rs" = "#rust", "#julia-dots")
    selector <- sprintf(".//d1:circle[contains(@style, 'fill: %s;')]", colour)
    points <- xml_find_all(doc, selector, ns)
    stopifnot(length(points) == 2L * n_tasks + 1L)  # Two panels and one legend key.
    for (p in points) {
      x <- as.numeric(xml_attr(p, "cx")) - size / 2
      y <- as.numeric(xml_attr(p, "cy")) - size / 2
      xml_name(p) <- "use"
      attrs <- c(x = x, y = y, width = size, height = size, fill = colour, `xlink:href` = symbol)
      xml_set_attrs(p, attrs, ns = ns)
    }
  }
  write_xml(doc, "paper/Figures/Figure2_TableAlgebra_speedup.svg")
  if (figures) write_xml(doc, "paper/Figures/figures-queries.svg")
}

# Both plots and the manuscript tables share one measurement snapshot.
queries <- read.csv("paper/data/queries.csv", check.names = FALSE)
stopifnot(nrow(queries) == 16L, !anyDuplicated(queries$case))
rust <- read.csv("paper/results/queries_rs.csv")
stopifnot(identical(unique(rust$case), queries$case))
for (phase in c("first", "warm")) {
  rows <- rust[rust$phase == phase, ]
  samples <- split(rows$ms, rows$case)
  queries[[paste0("dplyr-rs_", phase)]] <- vapply(samples[queries$case], median, numeric(1))
}
data <- expand.grid(task = queries$case, engine = names(colours), phase = phases)
columns <- outer(names(colours), c("first", "warm"), paste, sep = "_")
data$ms <- unlist(queries[as.vector(columns)], use.names = FALSE)
stopifnot(all(is.finite(data$ms)), all(data$ms > 0))
n_single <- 11L
# Center each set of markers on its operation.
offset <- 0.15
data$x <- as.integer(data$task) + offset * (as.integer(data$engine) - (length(colours) + 1) / 2)
verbs <- levels(data$task)
figure <- ggplot(data, aes(x, ms, colour = engine)) +
  geom_vline(xintercept = n_single + 0.5, linetype = "dashed", colour = "grey50") +
  geom_point(size = 4) +
  facet_wrap(~phase, ncol = 1, scales = "free_y", axes = "all_x") +
  scale_x_continuous(
    breaks = seq_along(verbs), labels = verbs, limits = c(0.5, length(verbs) + 0.5),
    expand = expansion(mult = 0)
  ) +
  scale_y_log10(
    breaks = 10^(-3:5),
    labels = scales::label_number(big.mark = ",", trim = TRUE, drop0trailing = TRUE),
    minor_breaks = scales::minor_breaks_log(detail = 5),
    expand = expansion(mult = 0.09)
  ) +
  scale_colour_manual(values = colours) +
  guides(colour = guide_legend(nrow = 1, byrow = TRUE)) +
  labs(x = NULL, y = "Median elapsed time (ms)", colour = NULL) +
  theme_bw(base_size = 14) +
  theme(
    legend.position = "top",
    legend.margin = margin(),
    legend.box.spacing = grid::unit(2, "pt"),
    legend.text = element_text(size = 12),
    strip.background = element_blank(),
    strip.text = element_text(size = 14, face = "bold", hjust = 0),
    # Separate tasks without splitting the markers within each task.
    panel.grid.major.x = element_blank(),
    panel.grid.minor = element_line(colour = "grey94"),
    panel.grid.minor.x = element_line(colour = "grey85"),
    axis.text = element_text(size = 13, colour = "grey20"),
    axis.text.x = element_text(angle = 45, hjust = 1)
  )
write_plot(figure, length(verbs))
