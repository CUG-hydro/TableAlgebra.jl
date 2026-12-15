#import "lib.typ": ink, teal, muted, rule, median, fixed, border, mid

#let submissions = csv("results/combinations.csv", row-type: dictionary)
#let stable = csv("results/combinations_stable.csv", row-type: dictionary)
#let dispatch = csv("results/specialization.csv", row-type: dictionary)
#let paired = csv("results/combinations_ab.csv", row-type: dictionary)

#let trials(data, variant, pass: "1") = {
  let field = if "package" in data.first() { "package" } else if "mode" in data.first() { "mode" } else { "workload" }
  let rows = data.filter(r => r.at(field) == variant and r.at("pass", default: "1") == pass)
  assert(rows.len() == 288)
  range(1, 7).map(i => {
    let run = rows.filter(r => r.round == str(i))
    assert(run.map(r => int(r.position)) == range(1, 49))
    assert(run.map(r => int(r.id)).sorted() == range(1, 49))
    run
  })
}
#let sums(runs, field) = runs.map(run => run.map(r => float(r.at(field))).sum())
#let total(runs, field) = median(sums(runs, field))
#let cumulative(runs, field) = {
  let series = runs.map(run => run.fold((0.0,), (xs, r) => xs + (xs.last() + float(r.at(field)),)))
  range(49).map(i => median(series.map(xs => xs.at(i))))
}
#let ab-jit(key) = fixed(total(trials(paired, key), "jit_ms"))
#let first-ms(key) = total(trials(submissions, key), "elapsed_ms")
#let stable-ms(key) = total(trials(stable, key), "stable_ms")
#let stable-ratio = fixed(stable-ms("R") / stable-ms("dplyr"))
#let first-query(key) = fixed(median(trials(submissions, key).map(run => float(run.first().elapsed_ms))))
#let late-jit(key) = total(trials(submissions, key).map(run => run.slice(24)), "jit_ms")
#let blue = rgb("2169ae")
#let purple = rgb("8346b5")
#let growth-stroke(key, color) = (paint: color, thickness: if key == "pure" { 1.9pt } else { 1.25pt }) + (
  if key == "R" { (dash: "dashed") }
  else if key == "dplyr" { (dash: "dotted") }
  else { (:) }
)
#let panel(title, data, lines, ceiling, field: "jit_ms", zoom: none, detail: false) = {
  set text(font: ("Helvetica Neue", "PingFang SC"), size: 8.5pt, fill: muted)
  set par(first-line-indent: 0pt, justify: false)
  let warm = field == "stable_ms"
  let focus-pure = zoom != none or detail
  let w = if focus-pure { 186pt } else { 131pt }
  let h = 75pt
  let x(i) = 27pt + i * w / 48
  let log-axis = (zoom != none and not warm) or (field == "jit_ms" and not detail)
  let scale(ms) = if log-axis { calc.log(1 + ms, base: 10) } else { ms }
  let y(ms) = 21pt + h * (1 - scale(ms) / scale(ceiling))
  let ticks = if log-axis { (0, 10, 100, 1000, ceiling) }
    else if warm { range(0, ceiling + 1, step: if detail { 10 } else { 20 }) }
    else if detail { range(0, ceiling + 1, step: 50) }
    else { (0, ceiling / 2, ceiling) }
  block(width: 100%, height: 36pt + h, {
    place(top + left, text(size: 10pt, weight: "bold", fill: ink, title))
    if zoom != none or detail {
      let top-y = y(if detail { ceiling } else { zoom })
      place(dx: x(0), dy: top-y, rect(width: w, height: y(0) - top-y,
        fill: rgb("e6f1f5"), stroke: 0.5pt + muted))
    }
    for val in ticks {
      place(dx: 0pt, dy: y(val) - 5pt, box(width: 23pt, align(right, str(int(val)))))
      place(dx: x(0), dy: y(val), line(length: w, stroke: rule))
    }
    for n in (0, 12, 24, 36, 48) {
      place(dx: x(n) - 8pt, dy: y(0) + 3pt, box(width: 16pt, align(center, str(n))))
    }
    for (key, label, color, ..offsets) in lines {
      let values = cumulative(trials(data, key), field)
      assert(values.last() <= ceiling)
      let pts = values.enumerate().map(((i, t)) => (x(i), y(t)))
      let dashed = key == "R" or (field == "jit_ms" and key == "pure")
      let stroke = if focus-pure { growth-stroke(key, color) }
        else if dashed { (paint: color, thickness: 1.35pt, dash: "dashed") }
        else { 1.4pt + color }
      place(top + left, curve(stroke: stroke, curve.move(pts.first()),
        ..pts.slice(1).map(p => curve.line(p))))
      if not focus-pure {
        let end = y(values.last())
        place(dx: x(48) - 2pt, dy: end - 2pt, circle(radius: 2pt, fill: color))
        let shift = offsets.at(0, default: 0pt)
        if calc.abs(shift) > 3pt {
          place(dx: x(48) + 2pt, dy: end, line(end: (5pt, shift), stroke: 0.55pt + color))
        }
        place(dx: x(48) + 9pt, dy: end - 5pt + shift, text(fill: color, weight: "bold", label))
      }
    }
  })
}
#let time-bars(title, lines, measure) = {
  set text(font: ("Helvetica Neue", "PingFang SC"), size: 9pt, fill: ink)
  set par(first-line-indent: 0pt, justify: false)
  let rows = lines.map(((key, label, color)) => (label, color, measure(key)))
  let longest = calc.max(..rows.map(row => row.last()))
  block(width: 100%, height: 111pt, {
    place(text(size: 10pt, weight: "bold", title))
    for (i, (label, color, ms)) in rows.enumerate() {
      let y = 21pt + 19pt * i
      let w = 124pt * ms / longest
      place(dy: y, text(fill: color, weight: "bold", label))
      place(dx: 55pt, dy: y, rect(width: w, height: 8pt, fill: color))
      place(dx: 61pt + w, dy: y, text(weight: "bold", fixed(ms)))
    }
  })
}
#let growth-totals(lines, first, warm) = {
  set text(font: ("Helvetica Neue", "PingFang SC"), size: 9pt, fill: ink)
  let first-ms = lines.map(line => total(trials(first, line.first()), "elapsed_ms"))
  let warm-ms = lines.map(line => total(trials(warm, line.first()), "stable_ms"))
  let bar(ms, peak, color) = {
    let width = 106pt * ms / peak
    box(width: width, height: 7pt, fill: color, baseline: 1pt)
    h(4pt)
    text(weight: "bold", fixed(ms, digits: 1))
  }
  grid(columns: (84pt, 1fr, 1fr), column-gutter: 8pt, row-gutter: 3pt, align: left + horizon,
    text(fill: muted)[实现], [*C　首遍 · 48 条合计 / ms*], [*D　预热后 · 48 条合计 / ms*],
    ..lines.enumerate().map(((i, (key, label, color))) => (
      [#box(move(dy: -2.6pt, line(length: 14pt, stroke: growth-stroke(key, color)))) #h(2pt) #label],
      bar(first-ms.at(i), calc.max(..first-ms), color),
      bar(warm-ms.at(i), calc.max(..warm-ms), color),
    )).flatten(),
  )
}
#let growth(focus-pure: false) = {
  let meta = if focus-pure { rgb("a86d00") } else { ink }
  let others = (
    ("TidierData", if focus-pure { [TidierData.jl] } else { [TidierData] }, rgb("cb3c33")),
    ("DataFramesMeta", if focus-pure { [DFMeta.jl] } else { [DFMeta] }, meta),
  )
  let native = ("dplyr", [默认], if focus-pure { rgb("7b8187") } else { teal })
  let pure = ("pure", [纯 Julia], purple)
  let r = ("R", [R dplyr], blue)
  if focus-pure {
    let rust = ("rust", [dplyr-rs], rgb("00785e"))
    let samples = csv("results/combinations_rs.csv", row-type: dictionary)
    let first = submissions + samples
    let warm = stable + samples
    let curves = others + (native, rust, r, pure)
    let bars = (r, others.last(), others.first(), native, pure, rust)
    let pair(title, label, data, field, ceiling, limit, low) = grid(columns: (1fr, 1fr), gutter: 10pt,
      panel(title, data, curves, ceiling, field: field, zoom: limit),
      panel(label, data, low, limit, field: field, detail: true),
    )
    return grid(columns: 1, row-gutter: 6pt,
      pair([A　首遍累计耗时 / ms], [局部放大 · 0–150],
        first, "elapsed_ms", 10000, 150, (native, rust, r, pure)),
      pair([B　预热后累计耗时 / ms], [局部放大 · 0–30],
        warm, "stable_ms", 80, 30, curves.filter(line => line.first() != "R")),
      align(center, text(size: 9pt, fill: muted)[已完成的查询数]),
      growth-totals(bars, first, warm),
    )
  }
  grid(columns: (1fr, 1fr), gutter: 10pt,
    panel([A　首遍累计耗时 / ms], submissions,
      (others.first(), others.last() + (-5pt,), r + (-13pt,), native + (-2pt,), pure + (9pt,)),
      8000, field: "elapsed_ms"),
    panel([A 局部放大　首遍累计耗时 / ms], submissions, (r, native + (-3pt,), pure + (5pt,)),
      160, field: "elapsed_ms"),
    panel([B　首遍累计编译耗时 / ms], submissions,
      (others.first() + (-2pt,), others.last() + (3pt,), pure + (-6pt,), native + (4pt,)),
      10000),
    time-bars([C　稳定执行 · 48 条合计 / ms], (r,) + others + (native, pure), stable-ms),
  )
}

#let packages = ("R", "DataFramesMeta", "TidierData", "dplyr", "pure")
#let name(key) = (R: "R dplyr", DataFramesMeta: "DataFramesMeta.jl", TidierData: "TidierData.jl",
  dplyr: "TableAlgebra.jl · 默认", pure: "TableAlgebra.jl · 纯 Julia").at(key)
#let fmt(ms) = if ms < 0.01 { "<0.01" } else { fixed(ms) }
#let package-row(key, label: none) = {
  let first = trials(submissions, key)
  let replay = trials(submissions, key, pass: "2")
  let jit(rows) = if key == "R" { [—] } else { fmt(total(rows, "jit_ms")) }
  let times = (fmt(total(first, "elapsed_ms")), jit(first), fmt(total(replay, "elapsed_ms")))
  let warm = fmt(stable-ms(key))
  if label != none { (label, ..times, warm) } else { (name(key), ..times, jit(replay), warm) }
}
#let paths-table() = {
  figure({
    set text(size: 9.6pt)
    table(columns: (2.35fr, 1fr, 1fr, 1fr, 1fr), align: (left, right, right, right, right),
      border, [TableAlgebra.jl 执行方式], [首遍全程], [其中编译], [原文重交], [稳定执行], mid,
      ..package-row("plain", label: [纯 Julia · 逐步执行]),
      ..package-row("pure", label: [纯 Julia · 统一指令]),
      ..package-row("dplyr", label: [默认 · 统一指令与 Rust]), border)
  }, caption: [同一组 48 条查询的累计耗时（ms，6 轮中位数）。逐步执行仅在临时副本中关闭指令合并，保留预编译设置。其余两行与图 6 来自同一批测量。])
}
#let comparison() = {
  set text(font: ("Helvetica Neue", "PingFang SC"), size: 9pt, fill: ink)
  set par(first-line-indent: 0pt, justify: false)
  let pair(title, data, field, low, high) = {
    let series = ("R", "dplyr", "pure").map(k => sums(trials(data, k), field))
    let x(t) = 24pt + (t - low) / (high - low) * 93pt
    let colors = (blue, teal, purple)
    let col(j) = (119pt, 148pt, 192pt).at(j)
    block(width: 100%, height: 130pt, {
      place(text(size: 10pt, weight: "bold", title))
      for (j, label) in ([■ R], [● 默认], [◆ 纯 Julia]).enumerate() {
        place(dx: col(j) - 9pt, box(width: 41pt, align(right, text(fill: colors.at(j), size: 8pt, label))))
      }
      for t in (low, (low + high) / 2, high) {
        place(dx: x(t), dy: 19pt, line(angle: 90deg, length: 92pt, stroke: rule))
        place(dx: x(t) - 11pt, dy: 114pt, box(width: 22pt, align(center, str(int(t)))))
      }
      for i in range(6) {
        let y = 25pt + i * 16pt
        let times = series.map(xs => xs.at(i))
        let (lo, hi) = (calc.min(..times), calc.max(..times))
        assert(low <= lo and hi <= high)
        place(dy: y - 5pt, text(fill: muted, [#(i + 1) 轮]))
        place(dx: x(lo), dy: y, line(length: x(hi) - x(lo), stroke: 0.7pt + muted))
        for (j, value) in times.enumerate() {
          let color = colors.at(j)
          let dy = if j < 2 and calc.abs(x(times.at(0)) - x(times.at(1))) < 5pt { (2 * j - 1) * 2.7pt } else { 0pt }
          place(dx: x(value) - 2.4pt, dy: y - 2.4pt + dy, {
            if j == 0 { square(size: 4.8pt, fill: color) }
            else if j == 1 { circle(radius: 2.4pt, fill: color) }
            else { rotate(45deg, square(size: 4.8pt, fill: color)) }
          })
          place(dx: col(j), dy: y - 5pt, box(width: 32pt, align(right, text(fill: color, fixed(value, digits: 1)))))
        }
      }
    })
  }
  grid(columns: (1fr, 1fr), gutter: 10pt,
    pair([A　首遍提交 / ms], submissions, "elapsed_ms", 70, 140),
    pair([B　稳定执行 / ms], stable, "stable_ms", 0, 90))
}

// The query grid advances the pre-filter first and the post-filter every 12 ids.
#let filter-group(r) = {
  let i = int(r.id) - 1
  calc.rem(i, 2) + 2 * calc.rem(calc.quo(i, 12), 2)
}
#let strata(label, group) = {
  let cells = packages.map(key => {
    let runs = trials(stable, key).map(run => run.filter(r => filter-group(r) == group))
    assert(runs.all(run => run.len() == 12))
    total(runs, "stable_ms")
  })
  (label, ..cells.map(x => fixed(x)))
}

== 连续提交 48 条不同查询，要等多久？ <growth>

先按测站对 `y` 求和，按站号排序；把测站换成区域，就是另一条查询。对同一张 10 万行整数表，交叉选择 2 个分组列（各 100 组）、3 种汇总（和、最小值、最大值）和 2 种排序（按组号，或按汇总值再按组号），得到 12 条查询。每条再分别采用@filters 的四种筛选方式，共 48 条。筛行保留 `x > 0`，筛组保留组号大于 50 的组。

#figure(comparison(), kind: image,
  caption: [每行比较同一轮 R dplyr 与 TableAlgebra.jl 两条路径的 48 条累计耗时，越靠左越快。左右横轴范围不同。A 逐条从解析到返回结果；B 另开进程，逐条预热查询函数，每条取 11 次调用的中位数后累加。],
) <comparison-fig>

#figure({
  set text(size: 9.5pt)
  table(columns: (auto, 1fr, 1fr, 1fr, 1fr, 1fr), align: (left, right, right, right, right, right),
    border, [累计耗时 / ms], [首遍全程], [其中编译], [重交全程], [其中编译], [稳定执行], mid,
    ..packages.map(package-row).flatten(), border)
}, caption: [四个包、五种执行方式。每轮各启新进程，按相同随机顺序提交查询，再原样重交。各列取 6 轮中位数。编译计入全程；R 未单独测量编译。])

*首遍提交与重交原文。* 首遍累计耗时，纯 Julia 六轮均低于 R，默认路径五轮低于 R。默认路径前两轮的第一条查询分别用了 41.78 和 39.71 ms，其中编译仅占 2.53 和 3.46 ms，不能用编译解释全部波动。重交相同文本时，R 六轮均快于默认路径。重交仍含解析与宏展开，不等于直接调用预热后的函数。

#figure({
  set text(size: 9.5pt)
  table(columns: (1.15fr, 0.9fr, 1.4fr, 1fr, 0.9fr, 1fr), align: (left, right, right, right, right, right),
    border, [筛选位置], [R dplyr], [DataFramesMeta], [TidierData], [默认], [纯 Julia], mid,
    ..strata("不筛选", 0), ..strata("仅汇总前", 1), ..strata("仅汇总后", 2), ..strata("汇总前后", 3), border)
}, caption: [按筛选位置分层的稳定耗时（ms）。各层含 12 条查询，独立取中位数，故加总不一定等于全表。]) <filters>

*纯 Julia 的优势集中在哪里？* 不在汇总前筛行的 24 条查询，默认路径与纯 Julia 的稳定累计耗时分别为 7.88 和 2.40 ms。先筛行的另 24 条，两者分别用时 7.64 和 7.39 ms。各子集先逐轮求和，再取中位数。

*如何确认结果一致？* 另用循环按组号把每行放入对应的组，独立计算参照结果。逐条核对列名、数值和行序，不要求整数和浮点数的存储类型相同。

#pagebreak()
== 首遍耗时中，有多少花在即时编译上？

#figure(growth(), kind: image,
  caption: [四包执行 48 条查询，各点取 6 轮累计耗时的中位数。A、B 横轴为查询数，A 右图放大左图底部三条曲线。B 仅计 Julia 即时编译，纵轴按耗时加 1 后取对数，刻度为原值。C 为预热后的累计耗时。DFMeta 指 DataFramesMeta.jl。],
) <growth-fig>

*A：用户等了多久？* 首条查询，R、默认路径和纯 Julia 分别用时 #first-query("R")、#first-query("dplyr") 和 #first-query("pure") ms。48 条合计，三者分别为 #fixed(first-ms("R"))、#fixed(first-ms("dplyr")) 和 #fixed(first-ms("pure")) ms。

*B：后 24 条新查询还要编译多久？* TableAlgebra.jl 两条路径每轮均不足 0.01 ms，DFMeta 和 TidierData.jl 分别为 #fixed(late-jit("DataFramesMeta")) 和 #fixed(late-jit("TidierData")) ms。

*C：预热后还要等多久？* R 用时 #fixed(stable-ms("R")) ms，是默认路径的 #stable-ratio 倍。纯 Julia 用时 #fixed(stable-ms("pure")) ms，六轮均最短；DFMeta 为 #fixed(stable-ms("DataFramesMeta")) ms，六轮均短于默认路径。

*机制实验：哪些变化会触发编译？* 以下只改变 TableAlgebra.jl 区分清单的规则，不再比较软件包。下表后三列各代表一种规则，同列编号相同表示清单类型相同。

#align(center, {
  set text(size: 9.5pt)
  table(columns: (auto, 2.8fr, 1fr, 1fr, 1.2fr), align: (right, left, center, center, center),
    border, [ID], [查询（均按组号升序）], [统一类型], [按指令数], [按操作序列], mid,
    [1], [按站分组 → 求和 → 排序], [①], [①], [①],
    [3], [按区域分组 → 求和 → 排序], [①], [①], [①],
    [9], [按站分组 → 求最大值 → 排序], [①], [①], [②],
    [10], [筛行 → 按站分组 → 求最大值 → 排序], [①], [②], [③], border)
})

1 与 3 只换分组列，三列编号均不变。1 与 9 换了汇总方法，指令数相同，只有最右列编号不同。9 与 10 相差一步筛行，后两列编号都变了。48 条查询的指令数为 3 至 6 条。

#let plan-jit(key) = total(trials(dispatch, key), "jit_ms")
#let plan-replay(key) = total(trials(dispatch, key, pass: "2"), "elapsed_ms")
#let plan-row(key, label, count) = (
  label, str(count), fixed(total(trials(dispatch, key), "elapsed_ms")),
  fixed(plan-jit(key)), fixed(plan-replay(key)),
)
#figure({
  set text(size: 10pt)
  table(columns: (1.7fr, 0.8fr, 1fr, 1fr, 1fr), align: (left, right, right, right, right),
    border, [区分清单的规则], [类型数], [首遍执行], [其中编译], [第二遍执行], mid,
    ..plan-row("shared", "统一类型", 1),
    ..plan-row("length", "按指令数", 4),
    ..plan-row("opcodes", "按操作序列", 24), border)
}, caption: [机制实验（ms）。固定执行器和 Rust 指令，仅改变未预编译的类型标签。从生成清单后开始计时。])

六轮首遍共 $6 times (1 + 4 + 24) = 174$ 次首次遇到新类型，均测到编译（73.62–112.80 ms）。沿用已有类型的 690 次调用中，687 次未测到编译，另 3 次各测到 0.92–1.15 ms。
