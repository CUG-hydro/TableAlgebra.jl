#import "lib.typ": ink, teal, muted, light, rule, fixed, median

#let samples = csv("results/query_backends.csv", row-type: dictionary)
#assert(samples.len() == 126)
#let cache = csv("results/cache.csv", row-type: dictionary)
#let cache-time(enabled) = median(cache.filter(r => r.workload == enabled).map(r => float(r.seconds)))
#let costs(key, backend) = {
  let rows = samples.filter(r => r.case == key and r.backend == backend)
  assert(rows.map(r => int(r.round)).sorted() == range(1, 8))
  (
    time: median(rows.map(r => float(r.elapsed_ms))),
    jit: median(rows.map(r => float(r.jit_ms))),
    share: median(rows.map(r => float(r.jit_ms) / float(r.elapsed_ms))),
  )
}

#let singles = (("选列", "select"), ("排序", "sort"), ("筛选", "filter"),
  ("分组", "group"), ("求和", "sum"), ("求最大值", "max"))
#let combos = (("选列 → 排序", "ordered"), ("筛选 → 分组 → 求和", "totals"),
  ("分组 → 求最大值 → 排序", "peaks"))
#let ms(x) = if x > 0 and x < 0.01 { "<0.01" } else { fixed(x) }

#let compile-figure() = {
  set text(font: ("Helvetica Neue", "PingFang SC"), size: 9.5pt, fill: ink)
  set par(justify: false, first-line-indent: 0pt)
  let blue = rgb("365d83")
  let title(color, body) = table.cell(colspan: 4, align: center, fill: color.lighten(91%),
    text(fill: color, weight: "bold", body))
  let section(body) = table.cell(colspan: 9, inset: (top: 5pt, bottom: 3pt),
    text(fill: muted, weight: "bold", body))
  let headings = ([首次], [其中编译], table.cell(colspan: 2, align: center, [编译占比]))
  let series(s, color) = {
    let bar = block(width: 100%, height: 5pt, fill: rgb("e5ecef"),
      block(width: s.share * 100%, height: 5pt, fill: color))
    (text(weight: "bold", fill: color, fixed(s.time)), ms(s.jit), bar,
      text(size: 9pt, fixed(100 * s.share, digits: 1) + "%"))
  }
  let row(name, key) = (name, ..series(costs(key, "default"), blue), ..series(costs(key, "pure"), teal))
  table(
    columns: (116pt, 43pt, 45pt, 1fr, 34pt, 43pt, 45pt, 1fr, 34pt),
    align: (left, right, right, left, right, right, right, left, right),
    inset: (x: 3pt, y: 3pt), stroke: none,
    [耗时 / ms], title(blue)[默认路径], title(teal)[纯 Julia],
    [查询], ..headings, ..headings,
    table.hline(stroke: rule), section[单个操作],
    ..singles.map(((name, key)) => row(name, key)).flatten(),
    table.hline(stroke: rule), section[首次提交的组合],
    ..combos.map(((name, key)) => row(name, key)).flatten(),
    table.hline(stroke: rule),
  )
}

#let probes() = {
  let pairs = csv("results/expansion_ab.csv", row-type: dictionary)
  let phase(key, enabled) = {
    let rows = pairs.filter(r => r.case == key and r.workload == enabled)
    assert(rows.len() == 4)
    let jit = median(rows.map(r => float(r.expand_jit)))
    let other = median(rows.map(r => float(r.expand_ms) - float(r.expand_jit)))
    (ms(jit), ms(other))
  }
  set text(size: 10pt)
  table(
    columns: (1.7fr, 1fr, 1fr, 1fr, 1fr), align: (left, right, right, right, right),
    stroke: none, inset: (x: 5pt, y: 3pt), fill: (_, y) => if y < 2 { light },
    [显式预编译], table.cell(colspan: 2, align: center, [关闭]),
    table.cell(colspan: 2, align: center, [开启]),
    [组合查询], [即时编译], [其余耗时], [即时编译], [其余耗时],
    ..combos.map(((name, key)) => (
      name, ..phase(key, "0"), ..phase(key, "1").map(x => text(fill: teal, weight: "bold", x)),
    )).flatten(),
    table.hline(stroke: rule),
  )
}
