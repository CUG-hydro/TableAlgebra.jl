#import "lib.typ": border, mid, fixed, median, teal
#import "compilation.typ": combos

#let packages = ("DataFramesMeta", "TidierData", "dplyr")
#let cache = csv("results/package_cache.csv", row-type: dictionary)
#let loads = csv("results/package_load.csv", row-type: dictionary)
#let runs = csv("results/package_query.csv", row-type: dictionary)
#let result(data, pkg, field, n, digits: 2) = {
  let values = packages.map(name => {
    let rows = data.filter(r => r.package == name)
    assert(rows.len() == n)
    median(rows.map(r => float(r.at(field))))
  })
  let value = values.at(packages.position(name => name == pkg))
  let label = fixed(value, digits: digits)
  if value == calc.min(..values) and field != "repeat_ms" {
    text(fill: teal, weight: "bold", label)
  } else { label }
}

== 同用 DataFrames，时间花在加载还是查询上？ <startup>

在同一个 Julia 1.13.4 环境中，比较 DataFramesMeta.jl 0.15.7 @framesmeta、TidierData.jl 0.17.2 @tidier 和 TableAlgebra.jl 0.1.1。三者使用相同版本的 DataFrames.jl（1.8.3）@frames。以下实验沿用图 2 的三条组合查询，不计入 16 项主基准。

#figure(
  {
    let direct = loads.filter(r => r.condition == "direct")
    let loaded = loads.filter(r => r.condition == "loaded")
    table(
      columns: (1.5fr, 1fr, 1fr, 1fr, 1fr), align: (left, right, right, right, right),
      border, [包], [生成缓存 / s], [直接 / ms], [增量 / ms], [再次 / ms], mid,
      ..packages.map(pkg => (
        pkg + ".jl", result(cache, pkg, "seconds", 3), result(direct, pkg, "load_ms", 7),
        result(loaded, pkg, "load_ms", 7), result(direct, pkg, "repeat_ms", 7, digits: 3),
      )).flatten(), border,
    )
  }, caption: [生成包缓存与加载包的时间。依赖已缓存，只重建目标包缓存，取 3 轮中位数。加载取 7 轮中位数，不含进程启动。直接加载和增量加载用不同进程；后者先加载 DataFrames。再次加载为直接加载后重复执行 `using`。],
)

*DataFramesMeta.jl 加载最快，TableAlgebra.jl 生成缓存的成本最高。* 即使已加载 DataFrames，导入 TableAlgebra.jl 仍比 DataFramesMeta.jl 多用约 130 ms。再次执行 `using` 时，三个包均已在内存中，耗时均约为 0.14 ms。生成缓存、加载包和首次执行查询是三笔不同的开销。

== 同一条管道，第一次与重复执行相差多少？

#figure(
  {
    set text(size: 10pt)
    table(
      columns: (1.4fr, 1.15fr, 1fr, 0.9fr), align: (left, left, right, right),
      border, [查询], [包], [首次 / ms], [稳定 / ms],
      ..combos.map(((label, key)) => {
        let data = runs.filter(r => r.case == key)
        (mid, table.cell(rowspan: 3, align: left + horizon, label),
          ..packages.map(pkg => (
            pkg + ".jl", result(data, pkg, "first_ms", 5, digits: 3),
            result(data, pkg, "stable_ms", 5, digits: 3),
          )).flatten())
      }).flatten(), border,
    )
  }, caption: [10 万行、100 组，单线程。包已加载、输入已就绪。每个包、每条查询各取 5 个新进程的中位数。首次从解析到返回结果；稳定执行先在各进程内取 21 次调用的中位数。三方均按同一参照核对列名、数值和行序。],
)

*首次执行，三条查询均以 TableAlgebra.jl 最快；稳定执行，三条均以 DataFramesMeta.jl 最快。* 与 DataFramesMeta.jl 相比，TableAlgebra.jl 首次提交每条查询少等 0.88 至 1.09 秒；稳定执行时，每次则多用 0.10 至 0.18 毫秒。前者影响交互分析的等待，后者在同一查询大量重复时才会累积。

这些差异不能全部归因于编译。三者虽共用 DataFrames 输入，执行分组和汇总的路径并不相同。此外，样本间也有波动：TableAlgebra.jl 筛选后分组求和的五次首次耗时为 5.29 至 55.04 ms，表中报告的是中位数，不是响应时间上限。
