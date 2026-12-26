# TableAlgebra.jl

[![Docs](https://github.com/CUG-hydro/TableAlgebra.jl/actions/workflows/docs.yml/badge.svg?branch=main)](https://cug-hydro.github.io/TableAlgebra.jl/)
[![CI](https://github.com/CUG-hydro/TableAlgebra.jl/actions/workflows/CI.yml/badge.svg)](https://github.com/CUG-hydro/TableAlgebra.jl/actions/workflows/CI.yml)
[![codecov](https://codecov.io/gh/CUG-hydro/TableAlgebra.jl/branch/main/graph/badge.svg)](https://codecov.io/gh/CUG-hydro/TableAlgebra.jl)

TableAlgebra.jl 在 Julia 中提供 R dplyr 风格的表格管道。用 `@dplyr` 直接处理原生 `DataFrame`，不用转换表格式，也能在筛选、变换和汇总中调用 Julia 函数，无需注册。

## 16 项查询实测

相对 R dplyr，TableAlgebra.jl 的首次执行加速比为 **3.17×（16/16 项更快）**，预热后稳定执行为 **5.85×（16/16 项更快）**。

稳定执行时，相对 DataFramesMeta.jl 的加速比为 **1.93×（14/16 项更快）**，相对 TidierData.jl 为 **2.12×（15/16 项更快）**。加速比按任务计算耗时中位数之比（对照实现 ÷ TableAlgebra.jl），再取几何平均。

![六种实现的首次与稳定执行耗时中位数。纵轴为毫秒，对数刻度，越低越快；紫色大点为 TableAlgebra.jl。](paper/Figures/Figure2_TableAlgebra_speedup.svg)

测试使用 Apple M5 Max，单线程。虚线左侧是 11 项单动词查询（各 10 万行），右侧是 5 项工作流（输入规模各异）。灰色的 TidyPolars 是可调用 Rust 的 Julia 接口，绿色齿轮表示独立的 Rust 实现 dplyr-rs。

R 和 Julia 的首次执行从解析查询计至返回结果，包含 Julia 的宏展开和即时编译，不含进程启动、包加载和数据准备。dplyr-rs 预先编译，从构建查询计划计至返回结果。稳定执行在同一进程中预热后重复计时。最近一轮只复测了 TableAlgebra.jl，其余实现沿用既有记录。见[统计口径与复现步骤](paper/README.md#文件与统计口径)。

TableAlgebra.jl 预编译通用表操作，不缓存查询结果。自定义函数首次处理新的列类型时仍可能即时编译，见[首次执行与预编译](docs/JULIA_FIRST_CALL.md)。

## 快速上手

比较各站高流量观测的极差：筛出流量大于 15 的记录，按站点汇总，只返回站点和流量极差。

```julia
using DataFrames, TableAlgebra

obs = DataFrame(site=["A", "B", "A", "B", "B"], Q=[20, 12, 30, 18, 22])
span(x) = maximum(x) - minimum(x)

result = @dplyr obs |>
    filter(Q > 15) |>
    group_by(site) |>
    summarise(Q_span = span(Q))
```

结果是两行 `DataFrame`：A 站的 `Q_span` 为 10，B 站为 4。`span` 接收每个站筛选后留下的流量列。

## 安装

需要 Julia 1.10 或更新版本。在 Julia REPL 中运行（DataFrames 使用本项目指定的版本）：

```julia
using Pkg
Pkg.add(url="https://github.com/CUG-hydro/DataFrames.jl", rev="01c5dc42642ccd1596f03a8ae02c65d3c59f4b63")
Pkg.add(url="https://github.com/kongdd/TableAlgebra.jl.git")
```

## API 速查

表动词写在 `@dplyr` 内。多步查询可用 `|>` 或 `@dplyr obs begin … end`，单步可直接传表，例如 `@dplyr summarise(obs, peak=maximum(Q); by=site)`。完整动词和选列语法见[函数速查](skills/tablealgebra/SKILL.md#tablealgebrajl-函数速查)。

- **列与函数：** 裸名称表示输入列，`!!value` 读取调用方变量。常用运算符按元素计算；`f(x)` 传入整列或组内列，`f.(x)` 逐元素调用。`mutate` 按书写顺序赋值，不修改输入；标量结果在组内重复，向量结果须与组内行数相同。`transmute` 只保留分组键和计算列。
- **分组：** `group_by(a, b)` 建立或替换分组，`add=true` 追加分组键，`ungroup()` 解除分组。`mutate`、`transmute`、`filter`、`summarise` 可用 `by=site`（或 `by=c(site, year)`）临时分组，结果不带分组。筛选与变换保留原行序，汇总按组首次出现的顺序返回；不能对已有分组的表再用 `by=`。
- **选列与批量计算：** `select(new=old)` 选列时改名，并自动保留分组键。非空表不能选成零列。`across(where(is_numeric), mean; na_rm=true)` 对每个所选数值列应用一个函数，自动选列时排除分组键；需要多个函数时可分别写多个 `across`。
- **汇总与计数：** `summarise` 也可写作 `summarize`，每个汇总表达式对每组返回一个值；`n()` 返回组内行数。内置数值汇总默认不跳过缺测，`na_rm=true` 跳过 `missing` 和 `NaN`；无有效值时 `sum` 返回零。`Int64` 求和返回 `Int64`，只在最终有效和越界时抛出 `OverflowError`。`count` 恢复原有分组，`tally` 去掉最后一层分组；`wt` 指定权重列并跳过缺测权重，`sort=true` 按结果降序；`count(...; drop=false)` 保留未观测的分类水平。
- **筛行、取极值与去重：** `filter` 不保留条件为 `missing` 的行；`slice_min`、`slice_max` 默认保留边界并列，可用 `with_ties=false` 取消并列，用 `na_rm=true` 排除缺测；`arrange` 即使有分组也对整表排序。`distinct` 保留每个组合首次出现的行，`n_distinct` 返回组合数；两者视正负零为相等，区分 `missing` 和 `NaN`。
- **连接与缺测：** 连接中同名的非键列按 DataFrames 的规则加后缀。`replace_missing(x, 0)` 只替换 `missing`，保留 `NaN`，可在宏内外使用，第二个参数也可以是另一列。
- **展开嵌套表：** `@dplyr events |> unnest(scores)` 把 `scores` 列中的表逐行展开，并保留外层标识。默认跳过空表，`keep_empty=true` 可保留空表对应的行；`names_sep="_"` 为展开列加上 `scores_` 前缀。
- **日期格式：** `mutate(month = date_format(time, "yyyy-mm"))` 可格式化日期、时间或整列，保留 `missing`。`date_format` 也接受 `Dates.DateFormat`，同一格式标记结构可复用编译，不改变 `Dates.format` 的行为。
- **反复按字符串列分组：** 可用 `obs[!, :site] = group_key(obs[!, :site])` 预先编码。编码列是只读快照，仍可按字符串读取，并保留 `missing` 和分组顺序；原列有变化时须重新编码。
