---
name: tablealgebra
description: 使用 TableAlgebra.jl 编写、精简或审查 Julia 表格处理代码。适用于将 R dplyr、tidyverse、data.table 脚本迁移为 @dplyr 管道，以及查询可用动词和选列语法。
---

# TableAlgebra.jl

先确定每一步的分组键、行数和输出列，再查下表选择动词。运行示例前加载 `using DataFrames, Statistics, TableAlgebra`。

## TableAlgebra.jl 编程风格

- 以 R tidyverse 为表达范式，Julia 为实现语言。
- 优先使用 @dplyr + |>，采用声明式数据处理。
- 优先使用 group_by、summarise、mutate、filter 等已有算子。
- 能用管道表达的逻辑，不手工循环、拆表、拼表。
- 保留算法必需的循环，不为了函数式而函数式。
- 尽量保持与 R 原版相当的代码长度和逻辑结构。
- 仅需排除匹配行时，用 `anti_join`；确实需要向量时才用 `pull`。

## 示例：提取累计降水量不超过 1 的事件名称

```julia
@dplyr data |>
    group_by(group, group_name) |>
    summarise(P = sum(P, na_rm=true)) |>
    filter(P <= 1) |>
    pull(group_name)
```

## 验证

用小样例核对行序、列名、分组和缺失值。迁移 R 时对照原结果，尤其检查阈值相等、空结果和重复键；无法运行原脚本时说明。

## TableAlgebra.jl 函数速查

写代码前先查表。以下动词用于 `@dplyr df |> ...`，不是独立导出的 Julia 函数。裸名称指列，`!!x` 引用外部变量。

| 任务                       | 可用动词                                             | 管道中的写法                             |
| -------------------------- | ---------------------------------------------------- | ---------------------------------------- |
| 筛行、去重                 | `filter`、`distinct`                                 | `filter(Q > !!threshold)`                |
| 排序、取前几行             | `arrange`、`head`                                    | `arrange(site, desc(Q))`                 |
| 按位置取行、抽样           | `slice`、`slice_head`、`slice_tail`、`slice_sample`  | `slice_head(n=3)`                        |
| 按值取最小或最大若干行     | `slice_min`、`slice_max`                             | `slice_max(Q; n=1, with_ties=false)`     |
| 选列、调整列序、提取向量   | `select`、`relocate`、`pull`                         | `pull(group_name)`                       |
| 改列名                     | `rename`、`rename_with`                              | `rename(flow=Q)`                         |
| 新增或修改列、仅保留计算列 | `mutate`、`transmute`                                | `mutate(anomaly=Q - mean(Q))`            |
| 分组、取消分组             | `group_by`、`ungroup`                                | `group_by(site, year)`                   |
| 分组汇总                   | `summarise`（别名 `summarize`）                      | `summarise(peak=maximum(Q, na_rm=true))` |
| 按指定列或已有分组计数     | `count`、`tally`                                     | `count(site)`                            |
| 按键连接                   | `left_join`、`right_join`、`inner_join`、`full_join` | `left_join(sites; by=site)`              |
| 按键保留匹配或未匹配的行   | `semi_join`、`anti_join`                             | `anti_join(bad; by=group_name)`          |
| 按行或列拼表               | `bind_rows`、`bind_cols`                             | `bind_rows(other)`                       |
| 宽长转换                   | `pivot_longer`、`pivot_wider`                        | `pivot_longer(Q_min:Q_max)`              |
| 嵌套、展开                 | `nest`、`unnest_longer`、`unnest_wider`              | `unnest_longer(data)`                    |
| 拆分、合并文本             | `separate`、`separate_rows`、`unite`                 | `separate_rows(tags; sep=",")`           |
| 删除或填补缺失值           | `drop_missing`、`fill_missing`                       | `drop_missing(Q)`                        |
| 查看数据、清理列名         | `summary`、`glimpse`、`clean_names`                  | `glimpse()`                              |

| 使用位置              | 辅助函数与语法                                                                      |
| --------------------- | ----------------------------------------------------------------------------------- |
| 选列                  | `x:y`、`c(x, y)`、`everything()`、`starts_with`、`ends_with`、`contains`、`matches` |
| 按类型选列            | `where(is_numeric)`，也可用 `is_number`、`is_integer`、`is_float`、`is_string`      |
| 批量变换或汇总        | `across(where(is_numeric), mean; na_rm=true)`                                       |
| 汇总统计              | `n()`、`n_distinct(x)`、`sum`、`mean`、`minimum`、`maximum`                         |
| 调用自定义 Julia 函数 | `f(x)` 传入整列或组内列，`f.(x)` 逐元素调用                                         |

参数和边界行为查 TableAlgebra.jl 仓库的 `README.md` 与 `test/`；不要直接套用 R 同名函数的参数。
