// From the repository root, with the bench dependencies from paper/README.md:
// cargo build --locked --profile julia --example paper_queries
// target_dir=$(cargo metadata --no-deps --format-version=1 | python3 -c 'import json,sys; print(json.load(sys.stdin)["target_directory"])')
// python3 -B paper/code/dplyr_rs.py "$target_dir/julia/examples/paper_queries" paper/results
// Rscript --vanilla bench/Figures/plot_verbs.R --figures
// typst compile paper/Figures.typ paper/Figures.pdf
#import "lib.typ": ink, muted, teal, border, mid, group, fixed, median, verbs, workflows, queries, query-cell, query-time
#import "combinations.typ": growth, package-row, submissions, trials, total, dispatch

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
// typst compile paper/Figures.typ paper/Figures.pdf
#let specialization = csv("results/specialization_pure.csv", row-type: dictionary)

= 项目架构：查询如何从宏展开走到执行？

#figure(image("Figures/project-architecture.svg", width: 100%), caption: [
  *TableAlgebra.jl 的主要函数调用。* 宏展开生成逐动词或融合执行代码；运行时只有进入计划路径才由 `run_plan` 分派。融合条件不满足或计划不适用时，相关分支回退到逐动词实现。启用原生后端时，基础无分组归约仍先尝试 Julia，未命中再交给 TidyPolars。
]) <project-architecture>

#pagebreak()
= 分组执行：哪些行进组，哪些组留下？

#figure(image("Figures/run-grouped-architecture.svg", width: 100%), caption: [
  *`run_grouped` 的两条执行路径。* 前置筛选作用于原表的行，后置筛选作用于汇总后的组。可直接寻址时，执行器按整数键定位槽位；否则先分区，再复用行索引完成多个汇总。若输入或计划无法处理，执行器可返回 `nothing`，由上层回退。
]) <run-grouped-architecture>

#pagebreak()
= 换一条查询，为什么能省下大部分即时编译时间？

*把变化写进数据，不写进类型。* 把 `sum([2, 3])` 改成 `sum([2, 3, 4])`，数组类型不变。TableAlgebra.jl 把查询也存成数组：加一步筛选、把求和换成求最大值，都只改数组内容。同一个执行函数读取不同的指令，可以复用已编译的机器码。

#figure(image("Figures/julia-mechanism.svg", width: 100%), caption: [
  *不同查询如何共用已编译的执行器。* `Step` 是一条指令，`Vector{Step}` 是实际使用的指令清单。B 为对照实验加一层包装 `Steps{Tag}`，只把 `Tag` 设为操作序列、指令条数或固定值 `nothing`。后者表示类型统一，并非清单为空。#link(<expanded-plans>)[附表解释 24、4、1 种类型的由来。]

  B 的三种包装类型均未预编译，条形长度表示清单生成后执行器内的即时编译耗时。C 使用包内预编译的执行器，两条路径的调度和分组算法也有变化，约 367 倍的编译耗时差距不能全归因于统一类型。B、C 均报告纯 Julia 首遍执行 48 条查询的累计耗时（6 轮中位数）。
]) <plan-types>

#pagebreak()
= 16 项查询：首次与稳定执行

*打开一张表，提交第一条查询，要等多久？* 计时前，包已加载，数据已在内存。R 和 Julia 从解析查询开始，计至结果表返回。dplyr-rs 用 Rust 的 `R!` 管道调用 Polars，从构建查询计划计至结果表返回；宏展开与编译在构建程序时完成，不计入图中。

#figure(image("Figures/figures-queries.svg", width: 100%),
  caption: [16 项查询的首次与稳定耗时中位数（单线程，对数轴，越低越快）。虚线左侧为 11 个单动词，右侧为 5 个工作流。单动词取 3 个新进程的首次执行和预热后 21 次执行的中位数，工作流分别为 5 个进程和 41 次。TidyPolars 路径可调用 Rust；TableAlgebra.jl 不加载原生库。绿色 Rust 齿轮标志表示独立的 dplyr-rs。],
) <single-queries>

*Rust 对照测了什么？* 本次补测 dplyr-rs（Polars 0.55.2，单线程），其余五组沿用原始记录。管道计时包括生成结果表；单独测 `group_by` 时，还要列出每组包含哪些行，不能只记下分组列名。连接和 Huber 回归等步骤通过 Polars 接口补齐。

#import "compilation.typ": cache-time
#import "startup.typ": loads, result
*预编译的时间花在哪里？* 依赖已缓存时，生成 TableAlgebra.jl 包缓存耗时 #fixed(cache-time("1")) 秒，去掉显式预编译后为 #fixed(cache-time("0")) 秒（4 对交替测量的中位数，不含 Rust 构建）。通常只在安装或更新时生成缓存。缓存有效时，新进程加载包耗时 #result(loads.filter(r => r.condition == "direct"), "dplyr", "load_ms", 7) ms（7 次中位数），不必重新生成缓存。

#pagebreak()
= 复用：换一条查询，还需要即时编译吗？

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

*横轴上的 48 指什么？* 六种实现每轮各用一个新进程，按相同的随机顺序执行 48 条不同的查询，输入表不变。#link(<query-catalog>)[附表列出全部命令和累计方法。]

#figure(growth(focus-pure: true), kind: image,
  caption: [
    A 为首遍累计耗时（计时范围同#ref(<single-queries>)），全景按 `log10(1 + ms)` 定位。B 为同一批查询预热后的累计耗时，每条取 11 次调用的中位数，不重新解析。右图线性放大阴影区，仅展示合计落在该区间的实现。A、B 均逐轮累加，再取 6 轮中位数；曲线图例在 C、D 左侧。C、D 的柱长分别缩放。
  ],
) <query-growth>

#figure(
  table(columns: (2.15fr, 1fr, 1fr, 1fr, 1fr), align: (left, right, right, right, right),
    border, [纯 Julia 执行方式], [首遍全程], [其中即时编译], [原文重交], [稳定执行], mid,
    ..package-row("plain", label: [逐步执行]),
    ..package-row("pure", label: [合并指令]), border),
  caption: [消融：同一批 48 条查询的累计耗时（ms，6 轮中位数）。固定纯 Julia 后端和预编译设置，只切换指令是否合并。原文重交仍含解析与宏展开。],
)

// 原有 Rust 路径示意图不作为主图；库存、扩展性实验在补齐可比口径前不列为正文主结果。
*为何与#ref(<plan-types>)B 的耗时不同？* 上表比较两条实际执行路径。#ref(<plan-types>)B 则固定执行器，只改变清单的类型标签，且不预编译实验用的包装类型。

#pagebreak()
= 附录候选：逐项原值

#let rust-samples = csv("results/queries_rs.csv", row-type: dictionary)
#let rust-median(row, phase, field: "ms") = median(rust-samples
  .filter(s => s.case == row.first() and s.phase == phase)
  .map(s => float(s.at(field))))
#let times(rows) = rows.map(r => (
  raw(r.first()),
  ..("first", "warm").map(phase => (
    ..cols(phase).enumerate().map(((i, key)) => series(i, query-cell(r, key))),
    text(fill: rgb("00785e"), fixed(rust-median(r, phase), digits: 3)),
  )).flatten(),
)).flatten()
#figure({
  set text(size: 8.5pt)
  set table(inset: (x: 1pt, y: 4pt))
  table(columns: (1.6fr, ..(0.89fr, 0.94fr, 1.1fr, 1.32fr, 0.8fr, 0.9fr) * 2),
    align: (left, ..(right,) * 12),
    border, [], group(6, [首次执行]), group(6, [稳定执行]),
    [查询], ..labels * 2, mid, ..times(verbs), mid, ..times(workflows), border)
}, caption: [耗时中位数（ms）。横线上方为单动词，下方为工作流。])

#let rss(rows) = (
  ..cols("rss_mib").map(k => fixed(median(rows.map(r => query-time(r, k))), digits: 1)),
  fixed(median(rows.map(r => rust-median(r, "first", field: "rss_mib"))), digits: 1),
)
#figure(
  table(columns: (1.4fr, ..(1fr,) * 6), align: (left, ..(right,) * 6),
    border, [任务集], ..labels, mid,
    [单动词], ..rss(verbs), [工作流], ..rss(workflows), [全部], ..rss(queries), border),
  caption: [首次查询进程峰值 RSS（MiB）。按各任务的进程间中位数汇总，再跨任务取中位数；不代表查询新增分配量。],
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

#let scheme-time(key, count, color) = {
  let runs = trials(specialization, key)
  let baseline = trials(dispatch, key)
  for (i, run) in runs.enumerate() {
    assert(run.map(t => (t.id, t.type)) == baseline.at(i).map(t => (t.id, t.type)))
    assert(run.map(t => t.type).dedup().len() == count)
  }
  let ms = fixed(total(runs, "jit_ms"))
  assert(read("Figures/julia-mechanism.svg").contains("width=\"" + ms + "\""))
  text(color, weight: "bold", [#count 种 / #ms ms])
}
#table(columns: (auto, auto, auto, 1fr), align: left, inset: (x: 3pt, y: 4pt),
  border, [按站查询], [本文方法], [写入长度], [写入操作序列], mid,
  [求和], [`Vector{Step}`], [`Steps{3}`], [`Steps{(:group, :sum, :sort)}`],
  [求最大值], [`Vector{Step}`], [`Steps{3}`], [`Steps{(:group, :max, :sort)}`],
  [先筛再求和], [`Vector{Step}`], [`Steps{4}`], [`Steps{(:filter, :group, :sum, :sort)}`], mid,
  [整批 48 条], scheme-time("shared", 1, purple), scheme-time("length", 4, teal),
  scheme-time("opcodes", 24, ochre), border)

- *1 种：只写元素类型。* 一条指令是一个 `Step`。无论存 3 条还是 6 条，都是 `Vector{Step}`。改变的是清单内容，执行器可以复用已编译的代码。
- *4 种：写入长度。* 求和换成求最大值，仍是 `Steps{3}`。加一次筛选才变成 `Steps{4}`。全部类型为 `Steps{3}`、`Steps{4}`、`Steps{5}`、`Steps{6}`。
- *24 种：写入操作序列。* 每种序列对应一种类型。长度不变，`:sum` 换成 `:max` 也会换类型。

#text(size: 9.5pt, fill: muted)[实验统一用 `Steps` 包装清单，本文方法固定为 `Steps{nothing}`。输入、查询及顺序相同，首遍即时编译耗时取 6 轮中位数。代码：#box[`paper/code/specialization.jl`]。]
