# 洪水识别与评估

`flood_divide` 根据实测流量划分洪水事件；`flood_evaluate` 按事件比较实测与模拟流量的洪峰、峰现位置和径流深。两者可串联，也可分别使用。

## 运行

在仓库根目录执行：

```sh
julia --project=. -e 'using Pkg; Pkg.resolve(); Pkg.instantiate()'
julia --project=. examples/flood.jl
```

交互式查看结果可使用 `julia --project=. -i examples/flood.jl`。水文函数也可通过 `using TableAlgebra` 直接使用。

## 网页

需要 Quarto 1.11 和 Julia 1.13。在仓库根目录运行：

```sh
JULIA_PROJECT="$PWD" quarto render examples
```

打开 `examples/_site/index.html`。网页分别展示洪水划分和洪水评估的输入、代码与实际输出。

## 输入

| 数据 | 必需列 | 说明 |
| --- | --- | --- |
| `df`：洪水识别 | `time`、`Q_obs` | 时间（`Date` 或 `DateTime`）和实测流量（m³/s），按时间升序排列。 |
| `df`：洪水评估 | `time`、`Q_obs`、`Q_sim` | 时间、实测流量和模拟流量；两列流量须使用相同的浮点向量类型。 |
| `info_events`：洪水评估 | `group_name`、`date_beg`、`date_end` | 事件名称及闭区间起止时间；可直接使用 `flood_divide` 的第二个返回值。 |

识别时，若 `df` 含降水列 `P`，累计降水量不超过 1 的事件会被剔除；不含 `P` 则不做此筛选。示例数据不含 `missing`；评估支持部分 `NaN`，但每个待评估事件的实测和模拟序列均须有有效值。示例使用等间隔时序，`dt` 应与实际间隔一致。

## 用法与结果

```julia
data, info_events = flood_divide(df, "example"; extend=1)
result = flood_evaluate(df, info_events; area=322, dt=1)
```

- `flood_divide`：`site` 用于查找站点配置；无配置时，默认流量起报阈值为 15 m³/s、洪峰阈值为 100 m³/s。`extend` 为事件两端延伸的小时数。返回事件时序 `data` 和事件信息 `info_events`。
- `flood_evaluate`：`area` 是流域面积（km²，默认 322）；`dt` 是时间步长（小时，默认 24）。`at_obs_peak=true` 时取实测洪峰时刻对应的模拟流量，默认分别取实测和模拟洪峰。每次调用评估一个站点。
- `result` 为长表：每个有效事件包含 `Qmax`（洪峰流量）、`Qtime`（洪峰在事件序列中的位置，从 1 开始）和 `R`（径流深，mm）三行；`obs`、`sim` 为实测和模拟指标，`err` 为模拟减实测，`err_permit` 为容许误差，`passed` 表示是否合格。空窗口不产生评估结果。

单独评估时，可自行提供事件窗口：

```julia
windows = DataFrame(group_name=["event1"],
    date_beg=[DateTime(2024, 1, 1)], date_end=[DateTime(2024, 1, 1, 3)])
result = flood_evaluate(df, windows; area=322, dt=1)
# 等价的向量接口
result = flood_evaluate(df.Q_obs, df.Q_sim, df.time, windows; area=322, dt=1)
```

评估不会排序输入；`Qtime` 按事件内数据的原始行序计算。
