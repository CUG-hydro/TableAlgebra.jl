#import "lib.typ": *
#set heading(numbering: "附录 A.1")
#counter(heading).update(0)

= 执行边界 <execution>

两套接口遵循整洁数据的行列约定 @tidy，按组拆分、计算和合并 @split。

*编译计时。* 在 Julia 1.13.4 和 DataFrames 1.8.3 下，交替测量保留和清空 `precompile.jl` 时 `Base.compilecache` 的耗时。两种条件均从临时副本生成包缓存，不含依赖安装。查询计时另用正常预编译的包，输入表和包已就绪。

*组合对照。* 输入含行号、循环 1,000 次的组号 0 至 99 和从 100,000 递减至 1 的整数 `x`。选列保留组号和 `x`，筛选保留 `x > 50000`，排序按 `x` 升序。先运行单步时，每个操作分别作用于原表，不传递中间结果。完整查询计时 `Core.eval` 与 `Meta.parse`，另用独立进程测量 `Meta.parse` 与 `macroexpand`，不含后续执行。每次计时后核对结果。单步与组合可能走不同路径，两者的编译时间不能相减来估计组合本身的成本。

*函数与类型。* Julia 按参数类型派发方法 @julia。TableAlgebra.jl 核对函数本身，而非只看名称。若将 `maximum` 重定义为极差，22 号站 2016 年的结果就是 985，而非 990。原生汇总要求所有汇总项和列类型均受支持；原生执行报错时不自动重算。

*列与参数。* 连续的 `Int64`、`Float64` 列可借用，非连续视图和可缺失列按需转换。字符串、日期、日期时间和布尔分组键按序编号，以阈值的插入位置比较，缺失键不入选。

*编译。* TableAlgebra.jl 利用 Julia 的预编译缓存 @cache 保存宏入口和常用方法，不预编译基准查询。Rust 的 `R!` 在编译时展开，运行时构造 Polars 计划 @polars，调用 `collect()` 才取回结果。专用代码的收益受编译成本、算子和硬件影响 @neumann @adaptive @queries，不能用首次与稳定耗时之差估算编译时间。

= 测站实验与结果核验 <checks>

*站年极值。* 固定种子 7361，120 站 × 10 年 × 每年 20 条，流量从整数 0 至 999 均匀抽取，行序随机打乱。第 2 节查询对应 Q3。先筛选再汇总会改变全部 202 组的最低值。

*达标比例。* 分母只计有限值，分子计其中流量不低于 100 的记录。

#align(center)[
  #table(columns: (auto, auto, auto, auto, auto), align: (left, right, right, right, left),
    border, [测站], [记录数], [有效数], [达标比例], [解释], mid,
    [A], [3], [2], [0.5], [恰好等于阈值也计入],
    [B], [2], [2], [0.0], [有观测，未达阈值],
    [C], [2], [0], [`missing`], [无有效观测，无法判断], border)
]

*跨语言核验。* 另生成 100 张含 7 至 106 行的表，覆盖并列峰值、重复键和缺测。达标比例、峰值与总量、并列峰值提取、多对多左连接共 400 组结果，列名、行序、缺失位置和数值均与 R 一致，Julia 输入表未改变。

*四步会话。* 各实现先与 Python 参照结果核对。预编译对照仅清空 `src/precompile.jl`，保留同一 Rust 库。四种条件轮换启动顺序，共 8 轮；每轮各用新进程依次执行 Q1 至 Q4。先在进程内求和，再跨进程取中位数。

*Rust 对照。* Rust 1.100.1、Polars 0.55.2，单线程。核对 Q3 并预热后，在 8 个进程中交替执行两种写法各 42 次，先在进程内、再跨进程取中位数。计时从构造计划到结果返回，不含编译和读表。

#pagebreak()
= 16 项基准的设计与结果 <benchmarks>

== 输入与核验

五种方式使用相同输入。Julia 端均用 DataFrames.jl @frames 的表。DataFramesMeta.jl（表中简称 DFMeta）@framesmeta 使用其宏；分组、连接、拼接和显式排序使用 DataFrames.jl 接口。TableAlgebra.jl 默认路径可调用 Rust；纯 Julia 路径不加载原生库，查询加 `julia_only=true`。

#figure(
  table(columns: (1.08fr, 0.68fr, 2.60fr), align: (left, right, left),
    border, [查询集或工作流], [输入行数], [计算内容与结果约束], mid,
    [单动词（11 项）], [100,000], [固定随机种子，覆盖变换、分组、连接及行列整理；连接右表 37 行。],
    [`species`], [87], [按物种计数并求平均身高，保留未知物种，忽略缺失身高，只报告至少两人的组。],
    [`hurricanes`], [20,778], [两键汇总、筛选和排序，返回 140 个风暴年组。],
    [`annual_peaks`], [20,778], [年度峰值连接回观测表，去除重复并保留并列风暴。],
    [`strong_winds`], [20,778], [改名、筛选和选列，保留重复观测与原始行序。],
    [`huber`], [365,000], [模拟门店日记录，逐店拟合稳健回归，返回 1,000 个斜率。], border),
  caption: [基准任务。前四个组合工作流使用 dplyr 随包数据 `starwars` 和 `storms`。],
)

计时前核对列名、行序、缺失位置和数值；分组另核对键、组序与组内行号。Julia 端共用同一 Huber 求解器，斜率按相对容差 $10^(-13)$ 核对。

== 计时与汇总

Apple M5 Max，单线程，无自定义系统镜像。R 4.6.2、dplyr 1.2.1、Julia 1.13.4、DataFrames.jl 1.8.3、DataFramesMeta.jl 0.15.7、TidierData.jl 0.17.2。

*首次执行。* 新进程加载包、备好内存表后，从解析查询到结果返回，计入宏展开、即时编译、排序、解组和构表；不计启动、安装预编译、加载包和准备输入。单动词取 3 个新进程的中位数，工作流取 5 个。

*稳定执行。* 首次调用后，在同一进程、同一输入上重复同一查询，单动词 21 次，工作流 41 次，取单次耗时中位数。进程内重复不等于独立会话 @measure。

*加速比。* 各项用对照耗时中位数除以 TableAlgebra.jl 耗时中位数，再取等权几何平均 @ratios。大于 1 表示 TableAlgebra.jl 更快。权重影响见#link(<weights>)[附录 D]。

#let implementations = ([R dplyr], [TidierData.jl], [DFMeta], [默认], [纯 Julia])
#let rss(rows) = metric-cols("rss_mib").map(k => fixed(median(rows.map(r => query-time(r, k))), digits: 1))
#figure(
  table(columns: (1.45fr, ..(1fr,) * 5), align: (left, ..(right,) * 5),
    border, [任务集], ..implementations, mid,
    [单动词（11 项）], ..rss(verbs), [工作流（5 项）], ..rss(workflows),
    [全部（16 项）], ..rss(queries), border),
  caption: [首次查询所在进程的峰值常驻内存（MiB）。先取各项的进程间中位数，再跨项取中位数。],
)

峰值含运行时、包、输入表与临时对象，不代表单次查询的新增分配量。

#pagebreak()
== 五种执行方式的绝对耗时与加速比

#let comparison(body, caption) = figure(
  table(columns: (1.48fr, ..(1fr, 1.23fr, 1fr) * 2), align: (left, ..(right,) * 6),
    border, [], group(3, [首次执行]), group(3, [稳定执行]),
    [汇总范围], ..implementations.slice(0, 3) * 2, mid, ..body, border),
  caption: caption,
)
#comparison((
  [单动词 · 默认], ..summary(verbs), [单动词 · 纯 Julia], ..summary(verbs, path: "TableAlgebra.jl"),
  mid, [工作流 · 默认], ..summary(workflows), [工作流 · 纯 Julia], ..summary(workflows, path: "TableAlgebra.jl"),
  mid, [*全部 · 默认*], ..total.map(x => strong(x)),
  [*全部 · 纯 Julia*], ..summary(queries, path: "TableAlgebra.jl").map(x => strong(x)),
), [TableAlgebra.jl 两条路径相对所列对照的加速比，按各项耗时比取几何平均。])

#let time-cols = metric-cols("first") + metric-cols("warm")
#let times(rows) = rows.map(r => (raw(r.first()), ..time-cols.map(k => query-cell(r, k)))).flatten()
#figure(
  {
    set text(size: 9.3pt)
    set table(inset: (x: 2pt, y: 5pt))
    table(columns: (1.60fr, ..(0.96fr, 1.30fr, 0.85fr, 0.89fr, 0.97fr) * 2),
      align: (left, ..(right,) * 10),
      border, [], group(5, [首次执行]), group(5, [稳定执行]),
      [查询], ..implementations * 2, mid,
      ..times(verbs), mid, ..times(workflows), border)
  }, caption: [耗时中位数（毫秒）。“默认”和“纯 Julia”均指 TableAlgebra.jl。横线上方为单动词，下方为工作流。],
)

#let workflow-wins = wins(workflows, path: "TableAlgebra.jl")
*首次与稳定的差别。* 纯 Julia 在 5 个工作流中首次有 #workflow-wins.at(0) 项快于 R，稳定后有 #workflow-wins.at(3) 项快于 R。`species` 的输入仅 87 行，纯 Julia 首次需 #fixed(case-time("species", "TableAlgebra.jl_first"), digits: 3) ms，稳定后需 #fixed(case-time("species", "TableAlgebra.jl_warm"), digits: 3) ms。

*微小差异。* 图 4 的红框只按中位数标记，不代表差异具有统计显著性。

*适用范围。* 部分查询用于开发调试，全部测量来自同一硬件，不能据此预测新任务或含启动、读表的端到端耗时。

#pagebreak()
= 加速比对任务构成的敏感性 <weights>

#let leaveout(xs) = range(xs.len()).map(i => geomean(xs.slice(0, i) + xs.slice(i + 1)))
#let leaveout-span(xs) = {
  let values = leaveout(xs)
  fixed(calc.min(..values)) + "–" + fixed(calc.max(..values))
}
*每次剔除一项查询，TableAlgebra.jl 默认路径相对 TidierData.jl 的首次加速比最低为 #fixed(calc.min(..leaveout(ratios(queries).at(1)))) 倍。* 本节仅分析默认路径。下图每行对应一项查询，两点越近，两种加速比越接近。

#let dotplot(rows) = {
  let width = 110mm
  let pos(x) = width * (calc.log(x, base: 10) + 0.1) / 3.4
  let labels = (1, 10, 100, 1000)
  let marker(x, color) = place(top + left, dx: pos(x) - 2.4pt, dy: 2pt, circle(radius: 2.4pt, fill: color))
  let strip(row) = block(width: width, height: 9pt)[
    #let first = query-time(row, "TidierData.jl_first") / query-time(row, "TidyPolars_first")
    #let warm = query-time(row, "TidierData.jl_warm") / query-time(row, "TidyPolars_warm")
    #for x in labels { place(top + left, dx: pos(x), line(end: (0pt, 11pt), stroke: 0.4pt + rgb("ccdadc"))) }
    #place(top + left, dx: pos(warm), dy: 4.4pt, line(length: pos(first) - pos(warm), stroke: 0.75pt + rgb("a1b7bc")))
    #marker(first, teal)
    #marker(warm, rgb("b45525"))
  ]
  set text(size: 9.5pt)
  grid(columns: (31mm, width), column-gutter: 4mm, row-gutter: 2pt, align: (right, left),
    [], block(height: 12pt, width: width, {
      for x in labels { place(top + left, dx: pos(x) - 3pt, [#x×]) }
    }),
    ..rows.map(r => (raw(r.first()), strip(r))).flatten(),
  )
}
#figure(dotplot(queries), kind: image, caption: [相对 TidierData.jl 的逐项加速比（对数轴）。#text(fill: teal)[● 首次执行]　#text(fill: rgb("b45525"))[● 稳定执行]。])

#let balanced = ratios(queries).map(xs => fixed(geomean((geomean(xs.slice(0, 11)), geomean(xs.slice(11))))))
#let medians = ratios(queries).map(xs => fixed(median(xs)))
#comparison((
  [两类各占一半], ..balanced, [比值中位数], ..medians, [逐项剔除范围], ..ratios(queries).map(leaveout-span),
), [更换汇总方式后的相对加速比（倍）。逐项剔除区间不是置信区间。])

原统计中，11 个单动词占 11/16 的权重。改为两类任务各占一半后，相对 TidierData.jl 的首次加速比从 #total.at(1) 变为 #balanced.at(1) 倍。

#pagebreak()
= 多键分组的保序编码与对照实验 <keys>

*编码条件。* 多个连续存储的整数键无缺失、合计不超过 63 位且分组前无筛选时，可合并为一个整数。字符串先按序编号。设第 $j$ 个键的范围为 $[l_j, u_j]$，当前值为 $x_j$，按键序拼接：

$ b_j = ceil(log_2 (u_j - l_j + 1)), quad c_0 = 0, quad c_j = 2^(b_j) c_(j-1) + (x_j - l_j). $

常量列不占位。首个不同键相差一个单位所产生的编码差，大于后续位段能抵消的最大差值，故编码无冲突且保持字典序。原键取自各组首行。$n$ 行、$k$ 个键的扫描与编码耗时为 $O(n k)$，额外键向量占 $8n$ 字节。

*配对设计。* 固定 Julia 查询和输入，仅替换 Rust 库。对照库按多键分组，实验库在满足条件时编码。固定种子 84023，每场景 32,768 行。三键查询汇总后筛选、排序，双键查询另核对原键恢复。两库逐项核对结果、行序和列类型。

*计时。* 共用 6 对新进程，轮换两库的启动顺序，预热后各测 13 批，每批 3 次。进程耗时取各批平均单次耗时的中位数。逐对计算降幅 $100 (1 - t_"实验" / t_"对照")$，再取中位数。此实验不计入 16 项基准。

#let paired = csv("results/packed_keys.csv", row-type: dictionary)
#let estimate(key, label) = {
  let rows = paired.filter(r => r.case == key)
  assert(rows.len() == 6)
  let changes = rows.map(r => 100 * (1 - float(r.packed_us) / float(r.control_us)))
  let fmt(x) = fixed(x, digits: 1)
  let time(field) = fmt(median(rows.map(r => float(r.at(field)))))
  (label, time("control_us"), time("packed_us"), fmt(median(changes)),
    fmt(calc.min(..changes)) + " 至 " + fmt(calc.max(..changes)), str(changes.filter(x => x > 0).len()) + "/6")
}
#figure(
  {
    set text(size: 9.5pt)
    set table(inset: (x: 4pt, y: 5.5pt))
    table(columns: (1.9fr, 0.83fr, 0.83fr, 0.86fr, 1.32fr, 0.62fr), align: (left, right, right, right, right, right),
      border, [输入特征], [对照 / µs], [实验 / µs], [降幅 / %], [降幅范围 / %], [更快], mid,
      ..estimate("region", [乱序三键]), ..estimate("sorted", [同一数据按三键排序]),
      ..estimate("repeatkey", [大整数、小跨度]), ..estimate("nullable_type", [允许缺失、实际无缺失]),
      ..estimate("shortkeys", [短字符串、低基数]), mid,
      ..estimate("prefilter", [分组前筛选]), ..estimate("incomplete", [键中存在缺失]),
      ..estimate("large_span", [位宽超限]), border)
  }, caption: [两库稳定耗时及配对降幅中位数。范围为六对观测的极值，末列为实验库更快的进程对数。],
)

*只有前两行单独改变了输入顺序。* 两者均输出 9,507 行，排序后常规分组已经更快，编码的净降幅从 45.7% 缩至 7.4%。

大整数键的跨度仅为 330，仍可编码。短字符串场景仅 3 对更快。表中后三种情形不启用编码；位宽超限时实验库 6 对均略慢，未单独测量判定开销。

#pagebreak()
#heading(numbering: none)[代码与数据可用性]

#link(project + "/blob/main/bench/README.md")[16 项基准复现步骤]　·　#link(project + "/blob/main/paper/README.md")[补充实验与版本说明]

*如何核对 48 条查询？* `paper/code/queries_48.R` 与 `paper/code/queries_48.jl` 使用同一编号。首遍与重交见 `paper/results/combinations.csv`，稳定执行见 `combinations_stable.csv`。按轮次与查询编号配对。四个包共五种执行方式，另设逐步执行对照。六种配置每轮串行运行，六轮中每种配置在每个位置各出现一次。TableAlgebra.jl 对 `Int64` 列用整数求和，可能溢出时以 `Int128` 累加，最终有效结果越界时报错。其他基准保留各自的实验版本。

*如何区分单步与组合的编译？* 图 2 的两种路径按轮次和查询配对，见 `paper/results/query_backends.csv`。早期独立诊断 `query_cost.csv` 中，`first` 为直接提交，`primed` 为逐一运行各步后再提交组合。按图 2 的组合顺序，后者的即时编译占比为 0%、0.003% 和 29.7%，不能直接解释为连接各步的成本。

`paper/data/queries.csv` 记录图 4 五种执行方式的耗时和峰值内存。任务与 README 主图相同，加入 DataFramesMeta.jl 后五方同轮复测。库存模拟使用独立的 #link(project + "/tree/f8e4899/bench")[f8e4899 版本]，单线程，计时前核对 120 行结果。成本相同时依次选较低的补货点和订货量。

#note[
```sh
julia --project=bench -L paper/code/stations.jl -e 'display(result)'
julia --project=bench paper/code/check_results.jl
python3 bench/scripts/workflows.py --case inventory --reps 5
typst compile paper/Paper.typ
```
]

#show bibliography: set text(size: 8.7pt, lang: "en")
#show bibliography: set par(leading: 0.5em, spacing: 0.35em, justify: false)
#show bibliography: set block(above: 5pt)
#bibliography("references.bib", title: [参考文献], style: "ieee")
