#let project = "https://github.com/kongdd/dplyr.rs"
#let ink = rgb("153643")
#let teal = rgb("11655f")
#let muted = rgb("48616a")
#let light = rgb("f0f6f5")
#let rule = 0.5pt + rgb("a3b8bd")
#let heavy = 0.9pt + ink

#let paper(title, subtitle, body) = {
  set document(title: title + "——" + subtitle, description: "TableAlgebra.jl 的跨查询代码复用、语义验证与性能评估")
  set page(paper: "a4", margin: (x: 24mm, top: 24mm, bottom: 23mm),
    header: [
      #set text(size: 9pt, fill: muted)
      TableAlgebra.jl　交互式数据分析中的跨查询代码复用 #h(1fr) 研究论文 · 初稿
      #line(length: 100%, stroke: rule)
    ],
    footer: context align(right, text(size: 9pt, fill: muted, counter(page).display("1 / 1", both: true))),
  )
  set text(lang: "zh", font: ("Libertinus Serif", "Songti SC"), size: 11.5pt, fill: rgb("17232a"))
  set par(justify: true, leading: 0.88em, spacing: 0.95em, first-line-indent: (amount: 2em, all: true))
  set heading(numbering: "1.1")
  show heading: set text(fill: ink, font: ("Libertinus Serif", "PingFang SC"))
  show heading.where(level: 1): set text(size: 15pt)
  show heading.where(level: 2): set text(size: 12pt, fill: teal)
  show raw: set text(font: "Menlo", size: 0.84em)
  show link: set text(fill: teal)
  show figure.caption: set text(size: 9.5pt, fill: muted)
  show figure.where(kind: table): set figure.caption(position: top)
  set table(stroke: none, inset: (x: 4pt, y: 4pt))

  align(center)[
    #text(size: 22pt, weight: "bold", fill: ink, title)\
    #text(size: 17pt, weight: "bold", fill: teal, subtitle)
  ]
  body
}

#let border = table.hline(stroke: heavy)
#let mid = table.hline(stroke: rule)
#let group(n, body) = table.cell(colspan: n, align: center, text(weight: "bold", body))
#let note(body) = block(width: 100%, inset: 9pt, fill: light, stroke: (left: 2pt + teal), body)

// Two worked examples: the arrows name the executor, not a second input.
#let execution-paths() = {
  set par(justify: false, leading: 0.55em, first-line-indent: 0pt)
  set text(size: 10pt, fill: ink)
  let sheet(rows) = grid(
    columns: (8pt, 10pt, 10pt), rows: 3.4pt, gutter: 0.8pt,
    fill: (x, y) => if y == 0 { ink } else if x == 0 { teal } else { rgb("c6dcda") },
    ..(([],) * (3 * (rows + 1))),
  )
  let step(engine, action) = {
    let color = if engine == "Julia" { teal } else { ink }
    grid(
      rows: (auto, 10pt, auto), align: center + horizon,
      text(fill: color, weight: "bold", engine),
      box(width: 86pt, height: 6pt, {
        place(left + horizon, line(length: 83pt, stroke: 0.9pt + color))
        place(right + horizon, polygon((0pt, 0pt), (6pt, 3pt), (0pt, 6pt), fill: color))
      }),
      action,
    )
  }
  let value(icon, label) = grid(
    rows: (31pt, auto), row-gutter: 4pt, align: center + horizon, icon, label,
  )
  let dot(body, fill: light, color: ink) = circle(
    radius: 10pt, fill: fill, inset: 0pt, align(center + horizon, text(fill: color, body)),
  )
  let valid = (dot([99]), dot([100], fill: teal, color: white))
  let samples(..items) = grid(columns: items.pos().len(), gutter: 3pt, ..items)
  let half = box(width: 27pt, height: 27pt, clip: true, radius: 50%, stroke: 0.8pt + teal,
    place(left, rect(width: 13.5pt, height: 27pt, fill: teal)),
  )
  grid(
    columns: (1fr, 1.25fr, 1fr, 1.25fr, 1fr), align: center + horizon,
    row-gutter: 9pt,
    grid.cell(colspan: 5, align: left, [*A　站年极值*]),
    value(sheet(6), [24,000 条观测]),
    step("Rust · Polars", [按站年求极值]),
    value(sheet(3), [1,200 个站年]),
    step("Rust", [筛选：峰值 ≥ 990]),
    value(sheet(1), [*202 个站年*]),
    grid.hline(stroke: rule),
    grid.cell(colspan: 5, align: left, inset: (top: 9pt), [*B　达标比例（A 站）*　`hit_rate` 自定义函数]),
    value(samples(..valid, dot([×], color: muted)), [3 条观测]),
    step("Julia", [排除缺测]),
    value(samples(..valid), [2 条有效观测]),
    step("Julia", [达标：流量 ≥ 100]),
    value(half, [*1/2 = 50%*]),
  )
}

// Each row pairs a language and its library with executable, selectable code.
#let query-grid(..items) = {
  set par(leading: 0.38em, justify: false)
  show raw: set text(size: 9pt)
  grid(
    columns: (31mm, 1fr), inset: (x: 8pt, y: 5pt),
    align: left + horizon,
    fill: (_, y) => if y == 0 { light } else if calc.even(y) { rgb("f5f7f8") },
    grid.hline(stroke: heavy),
    ..items.pos().chunks(3).map(((lang, package, code)) => (
      [#text(weight: "bold", fill: ink, lang)\ #text(size: 9pt, fill: teal, package)],
      code,
    )).flatten(),
    grid.hline(stroke: heavy),
  )
}

// The timing plot and tables share these query medians (ms) and peak RSS (MiB).
#let query-data = csv("data/queries.csv")
#let query-columns = query-data.first()
#let queries = query-data.slice(1)
#let verbs = queries.slice(0, 11)
#let workflows = queries.slice(11)
#let peers = ("R dplyr", "TidierData.jl", "DataFramesMeta.jl")
#let engines = peers + ("TidyPolars", "TableAlgebra.jl")
#let metric-cols(metric) = engines.map(engine => engine + "_" + metric)
#assert(query-columns == ("case",) + ("first", "warm", "rss_mib").map(metric-cols).flatten())
#assert(queries.len() == 16 and queries.all(r => r.len() == query-columns.len()))
#let query-cell(row, field) = row.at(query-columns.position(x => x == field))
#let query-time(row, field) = float(query-cell(row, field))
#let case-time(case, field) = query-time(queries.find(r => r.first() == case), field)
#let query-ms(case, metric) = metric-cols(metric).map(field => case-time(case, field))
#let annual-ratio = calc.round(case-time("annual_peaks", "TidierData.jl_first") / case-time("annual_peaks", "R dplyr_first"))
#let geomean(xs) = calc.exp(xs.map(calc.ln).sum() / xs.len())
#let median(xs) = {
  let ordered = xs.sorted()
  let mid = calc.quo(xs.len(), 2)
  (ordered.at(mid) + ordered.at(xs.len() - 1 - mid)) / 2
}
#let fixed(x, digits: 2) = {
  let scale = calc.pow(10, digits)
  let n = calc.round(calc.abs(x) * scale)
  let decimal = str(scale + calc.rem(n, scale)).slice(1)
  (if n > 0 and x < 0 { "−" } else { "" }) + str(calc.quo(n, scale)) + "." + decimal
}
#let ratios(rows, path: "TidyPolars") = {
  let compare(metric) = peers.map(peer => rows.map(r =>
    query-time(r, peer + "_" + metric) / query-time(r, path + "_" + metric)
  ))
  compare("first") + compare("warm")
}
#let wins(rows, path: "TidyPolars") = ratios(rows, path: path).map(xs => xs.filter(x => x > 1).len())
#let summary(rows, path: "TidyPolars") = ratios(rows, path: path).map(xs => fixed(geomean(xs)) + "×")
#let total = summary(queries)
