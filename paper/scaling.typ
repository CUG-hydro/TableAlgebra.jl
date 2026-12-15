#import "lib.typ": border, mid, fixed, median, geomean, teal, ink

#let packages = ("DataFramesMeta", "TidierData", "dplyr")
#let runs = csv("results/scaling.csv", row-type: dictionary)
#let key(r) = (r.case, r.rows, r.groups, r.order, r.step)
#let cases = runs.filter(r => r.round == "1" and r.package == "dplyr").map(r => {
  let obs = runs.filter(x => key(x) == key(r))
  let times = packages.map(pkg => {
    let rows = obs.filter(x => x.package == pkg)
    assert(rows.map(x => x.round).sorted() == ("1", "2", "3", "4", "5", "6"))
    median(rows.map(x => float(x.stable_ms)))
  })
  (..r, times: times)
})
#assert(cases.len() == 72 and runs.len() == 1296)
#let row(label, subset) = {
  let times = range(3).map(i => geomean(subset.map(r => r.times.at(i))))
  let fastest = subset.filter(r => r.times.last() == calc.min(..r.times)).len()
  (label, ..times.map(t => {
    let best = t == calc.min(..times)
    text(fill: if best { teal } else { ink }, weight: if best { "bold" } else { "regular" }, fixed(t, digits: 3))
  }),
    [#fastest / #subset.len()])
}

== 换一种数据排列，稳定执行的优势还在吗？ <scaling>

上一节的排序列恰好完全逆序。为区分数据排列和实现差异，我们将同一批记录分别按 `x` 升序、降序和随机顺序排列，行数取 1 万、10 万、100 万。三套包使用相同的输入与输出顺序，逐项核对结果。本节只比较稳定执行，不用它推断首次等待。

#figure(
  {
    set text(size: 10pt)
    let header = ([查询与条件], [DataFramesMeta], [TidierData], [TableAlgebra.jl], [最快场景数])
    let orders = (("ascending", "升序"), ("descending", "降序"), ("random", "随机"))
    table(
      columns: (1.8fr, 1.45fr, 1fr, 0.9fr, 1.1fr), align: (left, right, right, right, right),
      border, ..header,
      ..(("1", "连续整数"), ("1009", "稀疏整数")).map(((step, label)) => (
        mid, ..orders.map(((order, name)) => row([#label · #name], cases.filter(r =>
          r.case == "ordered" and r.step == step and r.order == order))).flatten(),
      )).flatten(),
      ..(("totals", "筛选求和"), ("peaks", "极值排序")).map(((kind, label)) => (
        mid, ..("10", "100", "1000").map(g => row([#label · #g 组], cases.filter(r =>
          r.case == kind and r.groups == g))).flatten(),
      )).flatten(), border,
    )
  }, caption: [72 个场景的稳定耗时（ms）。各场景先取每进程 11 次调用的中位数，再取 6 轮进程间中位数。各行按场景等权取几何平均，最短者加粗。末列为 TableAlgebra.jl 耗时最短的场景数。],
)

*没有一个包在所有场景中都最快。* 按各场景的耗时中位数，DataFramesMeta.jl、TidierData.jl 和 TableAlgebra.jl 分别在 53、7 和 12 个场景中最快。其中，TableAlgebra.jl 在 7 个场景的六轮测量中均领先。

*排序优势集中在乱序输入。* 选列后排序固定 100 组，整数排序键的相邻取值相差 1 或 1,009。两类键、三种规模共六个随机场景，TableAlgebra.jl 在每一轮均快于另外两者。但连续整数已经升序或降序时，六个场景都由另外两者领先。只选随机或逆序输入，会得到相反的判断。

以随机排列的连续整数为例，输入从 1 万增至 10 万、100 万行，TableAlgebra.jl 的稳定耗时依次为 0.032、0.455 和 6.073 ms，DataFramesMeta.jl 为 0.331、5.712 和 74.136 ms，TidierData.jl 为 0.331、5.744 和 75.296 ms。键值范围足够小时，TableAlgebra.jl 可以计数定位，避免逐对比较排序键。

*分组没有普遍优势。* 两条分组管道分别先筛去一半记录、按组求和并按组号排序，或求各组最大值并按极值排序。前者的 27 个场景中，TableAlgebra.jl 无一最快；后者仅 3 个场景最快。100 万行时，前者三套包按表中顺序分别用时 1.83、2.68 和 4.02 ms。

*适用范围。* 每轮更换随机种子，三套包的六种运行次序各用一次。分组键为等频整数，筛选求和时每组恰好保留一半记录。场景数反映试验设计，不代表用户任务的频率，不能据此推断字符串键、缺失值或组间规模悬殊时的表现。
