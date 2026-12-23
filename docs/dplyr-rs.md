不需要原生库。可选加速包 TidyPolars 单独安装：

```julia
using Pkg; Pkg.add(url="https://github.com/CUG-hydro/dplyr.rs.git", subdir="TidyPolars")
```

首次加载 TidyPolars 时，Julia 根据本机架构自动下载、校验并缓存配套的动态库，无需安装 Rust 或 R。两个包均未注册到 General；若运行示例，请另行执行 `Pkg.add("DataFrames")`。

| 系统                                      | 预编译库（ABI 3）      |
| ----------------------------------------- | ---------------------- |
| Windows                                   | x86_64                 |
| macOS                                     | ARM64（Apple Silicon） |
| Linux（Ubuntu 22.04 或兼容的 glibc 系统） | x86_64、ARM64          |

也可从 [GitHub Releases](https://github.com/CUG-hydro/dplyr.rs/releases) 下载对应平台的完整包，解压后执行 `Pkg.develop(path="/解压目录/dplyr-jl")` 并保留该目录。

### 源码编译

安装 Rust 后，在仓库根目录运行：

```sh
julia TidyPolars/deps/compile.jl
julia --project=julia -e 'using Pkg; Pkg.instantiate(); Pkg.precompile()'
julia --project=julia julia/examples/analysis.jl
```

`TidyPolars/deps/compile.jl` 用 Cargo 构建本平台的动态库，仅需构建一次；已有动态库时可用 `DPLYR_JL_LIBRARY` 指定绝对路径，跳过构建。运行脚本时不调用 Cargo。两个包的测试入口分别为 `julia --project=julia -e 'using Pkg; Pkg.test()'` 与 `julia --project=TidyPolars -e 'using Pkg; Pkg.develop(path="julia"); Pkg.test()'`；参见[性能对照](../bench/README.md)。

发布维护：`main` 和 PR 的 Linux CI 使用 Julia 最新稳定版运行完整测试。`julia-v*` 标签触发四个平台的编译、动态库入口检查和打包，仅在汇总阶段使用 Julia 标准库生成安装清单。发布完成后，将同一 Release 的 `Artifacts.toml` 更新到 `TidyPolars/Artifacts.toml` 并提交，后续通过 `Pkg` 安装的用户才会使用新库。新版动态库统一使用 `dplyr_` 前缀；若修改 ABI，须同步更新 Rust 返回的版本号、Julia 的 `ABI_VERSION` 和打包检查。
