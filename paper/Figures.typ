// Refresh this figure collection from existing data: ./paper/RunALL.sh
// To remeasure Rust results, use the bench dependencies from paper/README.md:
// cargo build --locked --profile julia --example paper_queries
// target_dir=$(cargo metadata --no-deps --format-version=1 | python3 -c 'import json,sys; print(json.load(sys.stdin)["target_directory"])')
// python3 -B paper/code/dplyr_rs.py "$target_dir/julia/examples/paper_queries" paper/results
#import "lib.typ": ink, muted, teal, light, border, mid, group, fixed, median, verbs, workflows, queries, query-cell, query-time
#import "combinations.typ": growth, package-row, submissions, trials, total, dispatch, ab-jit, stable-ms
#import "compilation.typ": cache-time

#set document(title: "TableAlgebra.jl — 论文图表审阅稿")
#set page(paper: "a4", margin: (x: 23mm, top: 20mm, bottom: 20mm),
  footer: context align(right, text(size: 9pt, fill: muted, counter(page).display("1 / 1", both: true))))
#set text(lang: "zh", font: ("Libertinus Serif", "Songti SC"), size: 11pt, fill: ink)
#set par(leading: 0.76em)
#set table(stroke: none, inset: (x: 3pt, y: 4pt))
#show heading: set text(font: ("Libertinus Serif", "PingFang SC"), fill: ink)
#show figure.caption: set text(size: 9.5pt, fill: muted)
#show figure.where(kind: table): set figure.caption(position: top)
#show raw: set text(font: "Menlo", size: 0.84em)

#let order = ("TableAlgebra.jl", "R dplyr", "DataFramesMeta.jl", "TidierData.jl", "TidyPolars")
#let labels = ([TableAlgebra.jl], [R dplyr], [DataFramesMeta.jl], [TidierData.jl], [TidyPolars], [dplyr-rs])
#let cols(metric) = order.map(k => k + "_" + metric)
#let purple = rgb("8346b5")
#let ochre = rgb("a45b00")
#let grey = rgb("7b8187")
#let series(i, body) = {
  if i == 0 { text(fill: purple, weight: "bold", body) }
  else if i == 4 { text(fill: grey, body) } else { body }
}

// Use $out from “Julia 三包对照” in paper/README.md (Julia 1.13.4, DataFrames 1.8.3, dplyr 0.1.1).
// From the repository root, after normal package precompilation:
// DPLYR_JL_LIBRARY='' python3 -Bu paper/code/startup.py "$out" specialization-pure > paper/results/specialization_pure.csv
// ./paper/RunALL.sh
#let specialization = csv("results/specialization_pure.csv", row-type: dictionary)

// The mechanism plot and its appendix use the same checked runs.
#let scheme(key, label, count, color) = {
  let runs = trials(specialization, key)
  let baseline = trials(dispatch, key)
  for (i, run) in runs.enumerate() {
    assert(run.map(t => (t.id, t.type)) == baseline.at(i).map(t => (t.id, t.type)))
    assert(run.map(t => t.type).dedup().len() == count)
  }
  (label: label, count: count, color: color, ms: total(runs, "jit_ms"))
}
#let schemes = (
  scheme("shared", [统一类型], 1, purple),
  scheme("length", [按指令条数], 4, teal),
  scheme("opcodes", [按操作序列], 24, ochre),
)

= 一条查询从宏展开到执行，会调用哪些函数？

#figure(image("Figures/project-architecture.svg", width: 100%), caption: [
  *TableAlgebra.jl 的主要函数调用。* `@dplyr` 展开时生成逐动词或合并执行的代码。运行时，只有进入计划路径的查询才由 `run_plan` 分派。不能合并或计划不适用时，相应步骤回退到逐动词实现。

  若计划只含无分组的简单归约，即使原生后端可用，`run_plan` 也先试 Julia。以六批货为例，#box[`y = Int64[4, 1, 6, 3, 2, 5]`] 记录每批件数。`n()` 直接读取行数 6，`sum(y)` 累加得到 21，两项各自计算，无须跨语言调用。只有 Julia 未能处理且已启用原生后端时，这类计划才交给 TidyPolars。
]) <project-architecture>

#pagebreak()
#figure(image("Figures/plan-reuse.svg", width: 100%), caption: [
  *同一张台账，甲统计全部批次，乙只统计晚发批次。* `d` 的三列依次为站号、晚发分钟数和件数，均为 `Vector{Int64}`。#ref(<plan-reuse>)至#ref(<shared-partition>)用这六行说明纯 Julia 合并执行的工作量，不是计时结果。\
  `d = DataFrame(site=[12,11,12,11,12,11], x=[8,0,3,6,-2,1], y=[4,1,6,3,2,5])`\
  甲：`@dplyr julia_only=true d |> group_by(site) |> summarise(total=sum(y))`\
  乙在分组前加上 `filter(x > 0)`。两份清单都是 `Vector{Step}`，执行器可复用已编译的代码，结果仍要重算。
]) <plan-reuse>

#pagebreak()
#figure(image("Figures/filter-mask.svg", width: 100%), caption: [
  *乙：只统计晚发批次，需要先取出一张新表吗？*\
  `@dplyr julia_only=true d |> filter(x > 0) |> group_by(site) |> summarise(total=sum(y))`\
  对照中，令 `t = 0`，单独执行 `filter(x > !!t)` 会返回一张四行三列的新表。乙的筛选条件相同，但筛选和汇总合并执行，按掩码 `101101` 直接读取原表第 1、3、4、6 行，无须复制这张表。
]) <filter-mask>

#pagebreak()
#figure(image("Figures/dense-groups.svg", width: 100%), caption: [
  *回到甲的六批货，再算每站的批次数和每批平均件数。*\
  `@dplyr julia_only=true d |> group_by(site) |> summarise(rows=n(), total=sum(y), avg=mean(y))`\
  与乙相比，11 号站多计了第 2 行准时发出的 1 件货。三项汇总共用一个累加槽：记下 3 批、共 9 件，就能算出平均每批 3 件，不必再读一遍 `y`。
]) <dense-groups>

#pagebreak()
#figure(image("Figures/shared-partition.svg", width: 100%), caption: [
  *仍看全部六批货，改问每站共发多少件、单批最多发多少件。*\
  `@dplyr julia_only=true d |> group_by(site) |> summarise(total=sum(y), peak=maximum(y))`\
  总件数和批次数推不出最大值。执行器按站分区，两项汇总共用同一份行号索引。这里两条指令相邻，又都读取 `y`，可合并扫描。按原表行号 2、4、6 读一遍，就知道 11 号站共发 9 件，单批最多 5 件。
]) <shared-partition>

#pagebreak()
= TableAlgebra.jl 如何减少编译和执行开销？

#figure({
  set text(font: ("Helvetica Neue", "PingFang SC"), size: 10.5pt)
  show raw: set text(size: 9.5pt)
  set par(leading: 0.55em, justify: false)
  set align(left)
  let question(id, body) = grid(columns: (22pt, 1fr), column-gutter: 8pt, align: left + horizon,
    box(width: 22pt, height: 22pt, radius: 3pt, fill: teal, align(center + horizon, text(white, weight: "bold", id))),
    text(size: 12.5pt, weight: "bold", body))
  let arrow = text(size: 15pt, fill: teal)[→]
  let stage(title, body) = grid(rows: 2, row-gutter: 5pt, align: center,
    text(fill: teal, weight: "bold", title), body)
  let flow(a, b, c) = grid(columns: (1fr, auto, 1fr, auto, 1fr), align: center + horizon,
    a, arrow, b, arrow, c)
  let pair(metric, from, before, to, after) = block(width: 100%, fill: light, inset: 9pt,
    grid(columns: (1fr, 85pt, 50pt, 35pt, 85pt, 42pt), align: (left, right, right, center, right, right).map(a => a + horizon),
      text(fill: muted, metric), from, strong(before), arrow, to, text(teal, weight: "bold", after)))

  question("A", [首次查询，哪些代码不必临时编译？])
  v(6pt)
  flow(stage([安装或更新时], [预编译常用的规划和执行代码]),
    stage([加载包时], [从有效的包缓存中读入代码]),
    stage([首次查询时], [只需补编译未覆盖的部分]))
  pair([首遍累计即时编译 / ms], [关闭显式预编译], ab-jit("0"), [开启显式预编译], ab-jit("1"))

  v(10pt)
  question("B", [换一条查询，为什么还能复用代码？])
  [`@dplyr` 把支持的步骤译成指令清单。一个 `Step` 是一条指令，列号和阈值作为值存入其中。]
  let step(body, fill: light) = block(width: 100%, fill: fill, radius: 2pt, inset: (y: 7pt), body)
  let tail = (step([按站分组]), arrow, step([合计件数]), arrow, step([按站号排序]))
  grid(columns: (20pt, 50pt, 17pt, 50pt, 17pt, 50pt, 17pt, 60pt, 1fr, 20pt, 75pt),
    row-gutter: 6pt, align: center + horizon,
    grid.cell(colspan: 8, align: left, text(teal)[*10 万行实验台账，两份指令清单*]),
    text(teal)[*清单类型*], [], [],
    [*甲*], text(muted)[全部批次], [], ..tail, [`Vector{Step}`], arrow,
    grid.cell(rowspan: 2, fill: ink, text(white)[*同一执行器*\ 从原表重算]),
    [*乙*], step(text(ochre)[*只留晚发*], fill: rgb("fff0db")), arrow, ..tail, [`Vector{Step}`], arrow)
  [Julia 通常按参数类型编译方法。增减步骤不改变*清单类型*，\ 其他参数类型相同时可复用已编译的代码。]
  let peak = calc.max(..schemes.map(s => s.ms))
  grid(columns: (92pt, 52pt, 1fr, 63pt), align: horizon, row-gutter: 7pt,
    [*清单类型对照*], [*类型数*], grid.cell(colspan: 2, [*首遍累计即时编译 / ms*]),
    ..schemes.map(s => (
      s.label, str(s.count), rect(width: s.ms / peak * 100%, height: 8pt, fill: s.color),
      align(right, strong(fixed(s.ms))),
    )).flatten())

  v(10pt)
  question("C", [预热后仍要重算，合并执行少做了什么？])
  [以乙为例。实验台账的站号为 1–100，最小站号是 1，因此按站分组时槽号恰好等于站号。]
  flow(stage([筛出晚发批次的行号], [第 3 行晚发 16 分钟]),
    stage([按行号读取原表的列], [14 号站，5,194 件]),
    stage([按站号直接累加], [第 14 个槽加 5,194]))
  [不必另建一张筛选后的表，也不必先把原表的行按组排列。]
  pair([预热后累计执行 / ms], [纯 Julia 逐步执行], fixed(stable-ms("plain")), [纯 Julia 合并执行], fixed(stable-ms("pure")))
}, kind: image, caption: [
  *复用的是代码，不是结果。* 三组对照均取自既有实验，非当前版复测。
  #align(left)[
    查询计时均用同一批 48 条查询（10 万行、100 组），逐轮累计后取 6 轮中位数。不同对照的耗时不可相减。

    *A*　固定原生库和 Julia 默认缓存设置，只切换显式预编译。首遍计时不含包加载。另测缓存生成：\ 依赖已缓存时，开启显式预编译使生成包缓存的耗时从 #fixed(cache-time("0")) 秒增至 #fixed(cache-time("1")) 秒（4 对中位数，不含 Rust 构建）。

    *B*　固定纯 Julia 执行器、输入、指令和提交顺序，只改清单包装 `Steps{Tag}` 的标签。三种包装均未预编译，清单生成后起计。#link(<expanded-plans>)[附表解释类型数。]无对应指令的用户函数可回退到 Julia 执行，新类型仍可能触发编译。

    *C*　仅合并符合条件的步骤。另开进程，逐条预热后各调用 11 次，取中位数再累加。启用原生后端时可交由 Rust 分组汇总（#fixed(stable-ms("dplyr")) ms）。各路径的调度、算法或后端不同，耗时差不能归因于单项优化。
  ]
]) <plan-types>

#pagebreak()
= 连续提交 48 条不同查询，要等多久？

// groups-head.csv is the header and first six rows of data/groups.csv.gz.
#grid(columns: (1fr, 47mm), column-gutter: 7mm, align: top,
  [*例子：查看发货台账。* `obs` 是 10 万条合成发货记录。每行是一批货：`site` 是发货站编号，`zone` 是收货片区编号，`x` 是实际发货比计划晚了多少分钟（负数表示提前），`y` 是该批货的件数。比如第 3 行：14 号站发往 41 号片区，晚发 16 分钟，共 5,194 件。发货站和片区各有 100 个编号，每个编号出现 1,000 次。],
  {
    set text(size: 9pt)
    let rows = csv("data/groups-head.csv")
    align(center, raw("head(obs)"))
    v(3pt)
    table(columns: (1fr,) * 4, align: right, inset: (x: 3pt, y: 1.1pt),
      border, ..rows.first().map(raw), mid, ..rows.slice(1).flatten(), border)
  },
)

*一条查询是什么？* 一条完整的命令，从原始台账生成一张新表。例如，第一轮实际先执行 `q20_zone`：筛出晚发批次，按收货片区加总件数，仅保留编号 51–100 的片区，再按总件数排序（并列时按编号）。这是一条查询，不是四条。第二条换成 `q14_site`：从原账按发货站加总全部批次的件数，也只报告编号 51–100。

*首遍如何计时？* 六种实现每轮各启新进程，包和数据就绪后按相同随机顺序提交#link(<query-catalog>)[48 条查询]。R 和 Julia 从解析起计，dplyr-rs 从构建计划起计（不含编译），均计至返回结果表。

#figure(growth(focus-pure: true), kind: image,
  caption: [
    A 为首遍累计耗时，全景按 `log10(1 + ms)` 定位。B 另开进程，逐条预热后各取 11 次调用的中位数，不重新解析。两图均逐轮累加，再取 6 轮中位数。右图线性放大阴影区，仅展示合计落在该区间的实现。C、D 分别缩放柱长。左侧图例中「默认」指本实验启用原生后端的 TableAlgebra.jl，「纯 Julia」不加载原生库。
  ],
) <query-growth>

#figure(
  table(columns: (2.15fr, 1fr, 1fr, 1fr, 1fr), align: (left, right, right, right, right),
    border, [纯 Julia 执行方式], [首遍全程], [其中即时编译], [原文重交], [稳定执行], mid,
    ..package-row("plain", label: [逐步执行]),
    ..package-row("pure", label: [合并指令]), border),
  caption: [消融：同一批 48 条查询的累计耗时（ms，6 轮中位数）。固定纯 Julia 后端和预编译设置，\ 在临时副本中关闭合并，得到逐步执行对照。原文重交仍含解析与宏展开。],
)

// 原有 Rust 路径示意图不作为主图；库存、扩展性实验在补齐可比口径前不列为正文主结果。
*为何与#ref(<plan-types>)B 不同？* 上表的即时编译耗时反映整条路径，合并后调度和分组算法也变了。只有#ref(<plan-types>)B 固定执行器，单独比较清单类型的影响。

#pagebreak()
= 16 项查询：首次与稳定执行

*若每次只提交一条查询，要等多久？* 与#ref(<query-growth>)连续提交不同，这里每项单独启动进程。包已加载，数据已在内存。R 和 Julia 从解析查询开始，计至结果表返回。dplyr-rs 用 Rust 的 `R!` 管道调用 Polars，从构建查询计划计至结果表返回；宏展开与编译在构建程序时完成，不计入图中。

#figure(image("Figures/Figure2_TableAlgebra_speedup.svg", width: 100%),
  caption: [16 项查询的首次与稳定耗时中位数（单线程，对数轴，越低越快）。虚线左侧为 11 个单动词，右侧为 5 个工作流。单动词取 3 个新进程的首次执行和预热后 21 次执行的中位数，工作流分别为 5 个进程和 41 次。TidyPolars 路径可调用 Rust；TableAlgebra.jl 不加载原生库。绿色 Rust 齿轮标志表示独立的 dplyr-rs。],
) <single-queries>

*Rust 对照测了什么？* dplyr-rs 使用 Polars 0.55.2，单线程。TableAlgebra.jl 单独复测，其余实现沿用既有记录。管道计时包括生成结果表；单独测 `group_by` 时，还要列出每组包含哪些行，不能只记下分组列名。连接和 Huber 回归等步骤通过 Polars 接口补齐。

#import "startup.typ": loads, result
*预编译的时间花在哪里？* TableAlgebra.jl 通常只在安装或更新时生成包缓存，耗时见#ref(<plan-types>)A。缓存有效时，新进程加载包耗时 #result(loads.filter(r => r.condition == "direct"), "dplyr", "load_ms", 7) ms（7 次中位数），不必重新生成缓存。

#pagebreak()
= 附录候选：逐项原值

#let rust-samples = csv("results/queries_rs.csv", row-type: dictionary)
#let rust-median(row, phase, field: "ms") = median(rust-samples
  .filter(s => s.case == row.first() and s.phase == phase)
  .map(s => float(s.at(field))))
#let query-table = table.with(
  columns: (15fr, 17fr, 10fr, 21fr, 14fr, 13fr, 10fr), align: (left, ..(right,) * 6),
)
#let times(rows, phase) = rows.map(r => (
  raw(r.first()),
  ..cols(phase).enumerate().map(((i, key)) => series(i, query-cell(r, key))),
  text(fill: rgb("00785e"), fixed(rust-median(r, phase), digits: 3)),
)).flatten()
#let timing-section(title, phase) = (
  group(7, title), [查询], ..labels, mid,
  ..times(verbs, phase), mid, ..times(workflows, phase),
)
#figure(
  query-table(border, ..timing-section([首次执行], "first"), border,
    ..timing-section([稳定执行], "warm"), border),
  caption: [耗时中位数（ms）。横线上方为单动词，下方为工作流。],
)

#let rss(rows) = (
  ..cols("rss_mib").map(k => fixed(median(rows.map(r => query-time(r, k))), digits: 1)),
  fixed(median(rows.map(r => rust-median(r, "first", field: "rss_mib"))), digits: 1),
)
#figure(
  query-table(border, [任务集], ..labels, mid,
    [单动词], ..rss(verbs), [工作流], ..rss(workflows), [全部], ..rss(queries), border),
  caption: [首次查询进程峰值 RSS（MiB），非查询新增分配量。各任务先取进程间中位数，再跨任务取中位数。],
)

#pagebreak()
= 附录候选：#ref(<query-growth>) 的 48 条查询 <query-catalog>

表中每行对应两条命令：左侧按发货站汇总，右侧按收货片区汇总；两条的筛选、汇总、排序相同。「筛晚发批次」指汇总前保留 `x > 0`；「筛编号」指汇总后只报告编号 51–100。「按汇总值」遇到并列时按编号排序。

// Display order follows queries_48.jl; IDs follow the benchmark grid in combinations.jl.
#let filters = ((0, [不筛]), (1, [筛晚发批次]), (12, [筛编号]), (13, [两处都筛]))
#let ops = ((0, [总件数]), (8, [单批最多件数]), (4, [单批最少件数]))
#let sorts = ((0, [按编号]), (24, [按汇总值]))
#let catalog = filters.enumerate().map(((i, (filter-id, filter))) =>
  ops.enumerate().map(((j, (op-id, op))) =>
    sorts.enumerate().map(((k, (sort-id, sort))) => {
      let n = 1 + 6 * i + 2 * j + k
      let prefix = "q" + (if n < 10 { "0" } else { "" }) + str(n)
      let id = 1 + filter-id + op-id + sort-id
      (filter: filter, op: op, sort: sort, site: prefix + "_site", zone: prefix + "_zone", id: id)
    })
  ).flatten()
)
#figure({
  set text(size: 9pt)
  table(columns: (1fr, 1fr, 1fr, 1.3fr, 1.3fr), align: left, inset: (x: 3pt, y: 2.1pt),
    border, [筛选], [汇总], [排序], [按发货站分组], [按收货片区分组],
    ..catalog.map(rows => (mid, ..rows.map(r => (
      r.filter, r.op, r.sort, [#raw(r.site)（#r.id）], [#raw(r.zone)（#(r.id + 2)）],
    )).flatten())).flatten(), border)
}, caption: [#ref(<query-growth>) 的全部命令。括号内是日志中的查询 ID，不是执行先后。])

#let example-run = trials(submissions, "pure").first().slice(0, 3)
#let name-by-id(id) = {
  let r = catalog.flatten().find(r => id in (r.id, r.id + 2))
  if id == r.id { r.site } else { r.zone }
}
#figure({
  set text(size: 9.5pt)
  table(columns: (1fr, 1.25fr, 1fr, 1fr), align: (left, left, right, right),
    border, [提交位置], [刚跑完的命令], [本条 / ms], [累计 / ms], mid,
    ..example-run.enumerate().map(((i, r)) => (
      r.position, raw(name-by-id(int(r.id))), fixed(float(r.elapsed_ms), digits: 3),
      fixed(example-run.slice(0, i + 1).map(x => float(x.elapsed_ms)).sum(), digits: 3),
    )).flatten(), border)
}, caption: [示例：第 1 轮纯 Julia 首遍的前三条。横轴走到 3 时，把前三条耗时相加；#ref(<query-growth>) 再对同一位置的 6 轮累计值取中位数。])

代码：`paper/code/queries_48.jl`、`paper/code/queries_48.R` 逐条列出命令；`paper/code/combinations.jl` 与 `paper/code/combinations.R` 负责实测。dplyr-rs 查询见 `examples/paper_queries.rs`。D 面板另开进程，每条预热后调用 11 次取中位数，再把 48 条加总。

#pagebreak()
= #ref(<plan-types>)B：48 条查询，为什么有 1、4 或 24 种类型？ <expanded-plans>

*三种方案都把相同的 48 条查询各执行一次。* 只改清单类型，不改指令。

== 第一步：固定按站分组、求和，有 8 种筛选和排序组合

分组、求和、排序必做。两处筛选和第二个排序条件各自可选，共 *2 × 2 × 2 = 8* 种组合。

#table(columns: (auto, 1fr, 1fr, 1.3fr, auto), align: (center, left, left, left, center),
  inset: (x: 4pt, y: 4pt),
  border, [组合], [求和前], [求和后], [排序依据], [指令条数], mid,
  [1], [不筛], [不筛], [站号], [*3*], mid,
  [2], [只留晚发批次], [不筛], [站号], [*4*],
  [3], [不筛], [只留 51–100 号站], [站号], [*4*],
  [4], [不筛], [不筛], [总件数、站号], [*4*], mid,
  [5], [只留晚发批次], [只留 51–100 号站], [站号], [*5*],
  [6], [只留晚发批次], [不筛], [总件数、站号], [*5*],
  [7], [不筛], [只留 51–100 号站], [总件数、站号], [*5*], mid,
  [8], [只留晚发批次], [只留 51–100 号站], [总件数、站号], [*6*], border)

#grid(columns: (1fr, 1fr), column-gutter: 10pt, row-gutter: 3pt,
  [*组合 1：3 条指令*（`q01_site`）], [*组合 8：6 条指令*（`q20_site`）],
  [```julia
  @dplyr d |>
    group_by(site) |>
    summarise(score = sum(y)) |>
    arrange(site)
  ```],
  [```julia
  @dplyr d |>
    filter(x > 0) |>
    group_by(site) |>
    summarise(score = sum(y)) |>
    filter(site > 50) |>
    arrange(score, site)
  ```],
)

*右边为什么是 6 条，不是 5 条？* 两次 `filter` 各加 1 条。`arrange(score, site)` 先按总件数排，并列再按站号排，比左边多 1 条排序指令。合计 *3 + 2 + 1 = 6* 条。

== 第二步：从 8 种组合到 24 种操作序列，再到 48 条查询

- *8 × 3 = 24 种操作序列。* 求和、求最大值、求最小值各有上表的 8 种组合。
- *24 × 2 = 48 条查询。* 每种序列分别按站、按片区执行。#link(<query-catalog>)[上一页每行就是一对。]

== 第三步：看 Julia 类型的花括号 `{}` 里写了什么

*逐列往下看：换汇总方法、加一次筛选，类型变不变？* 表中用 `:sum` 等符号代替操作码。

#table(columns: (auto, auto, auto, 1fr), align: left, inset: (x: 3pt, y: 4pt),
  border, [按站查询], [本文方法], [写入长度], [写入操作序列], mid,
  [求和], [`Vector{Step}`], [`Steps{3}`], [`Steps{(:group, :sum, :sort)}`],
  [求最大值], [`Vector{Step}`], [`Steps{3}`], [`Steps{(:group, :max, :sort)}`],
  [先筛再求和], [`Vector{Step}`], [`Steps{4}`], [`Steps{(:filter, :group, :sum, :sort)}`], mid,
  [整批 48 条], ..schemes.map(s => text(s.color, weight: "bold", [#s.count 种 / #fixed(s.ms) ms])), border)

- *1 种：只写元素类型。* 一条指令是一个 `Step`。无论存 3 条还是 6 条，都是 `Vector{Step}`。改变的是清单内容，执行器可以复用已编译的代码。
- *4 种：写入长度。* 求和换成求最大值，仍是 `Steps{3}`。加一次筛选才变成 `Steps{4}`。全部类型为 `Steps{3}`、`Steps{4}`、`Steps{5}`、`Steps{6}`。
- *24 种：写入操作序列。* 每种序列对应一种类型。长度不变，`:sum` 换成 `:max` 也会换类型。

#text(size: 9.5pt, fill: muted)[实验统一用 `Steps` 包装清单，本文方法固定为 `Steps{nothing}`。输入、查询及顺序相同，首遍即时编译耗时取 6 轮中位数。代码：#box[`paper/code/specialization.jl`]。]

#pagebreak()
= 补充　分组执行：哪些行进组，哪些组留下？

#figure(image("Figures/run-grouped-architecture.svg", width: 100%), numbering: none, caption: [
  *`run_grouped` 的两条执行路径。* 前置筛选作用于原表的行，后置筛选作用于汇总后的组。可直接寻址时，执行器按整数键定位槽位；否则先分区，再复用行索引完成多个汇总。若输入或计划无法处理，执行器可返回 `nothing`，由上层回退。
]) <run-grouped-architecture>
