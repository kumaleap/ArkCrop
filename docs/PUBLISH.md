# 发布 ArkCrop 到 OpenHarmony 三方库中心仓

发布单元是 `crop` 模块的 Release HAR。包名为 `@ark/crop`。GitHub Release 和 OHPM 中心仓使用同一份 HAR。示例中的 `1.0.0` 在发下一个版本时替换为实际版本。

## 1. 准备环境与版本

使用 DevEco Studio 的 OHPM、Hvigor 和 Node.js，把 `ohpm`、`hvigorw`、`node`、`tsc`、`sh` 和 `tar` 加入 PATH，配置 `DEVECO_SDK_HOME`。以下命令在 macOS 的仓库根目录执行。

```bash
if [ ! -f build-profile.json5 ]; then cp build-profile.example.json5 build-profile.json5; fi
ohpm install
ohpm info @ark/crop latest --registry https://ohpm.openharmony.cn/ohpm/
```

首次发布前，查询可能返回 404。这不代表已获得组织权限。请在 [OpenHarmony 三方库中心仓](https://ohpm.openharmony.cn/) 确认发布账号对 `@ark` 有发布权限。已发布并审核通过的版本号不能重复使用。

- 在 [模块配置](../crop/oh-package.json5) 更新版本、描述、作者联系方式、仓库、许可证、关键词和兼容性。保持配置为标准 JSON 语法，便于发布脚本直接读取。
- 在 [更新日志](../crop/CHANGELOG.md) 增加本版变更。修改 [模块 README](../crop/README.md) 的版本徽章、示例图链接、Release 链接、安装示例和 API 说明，同步 [使用示例](../crop/example/README.md)。
- 检查仓库和模块内的 Apache-2.0 许可证。发布包保留 ArkTS 源码，上传前核对归档中没有本地配置、密钥和个人数据。

## 2. 生成首页并校验 HAR

```bash
node tools/prepare-release.mjs --sync-readme
node tools/prepare-release.mjs
```

第一条命令根据模块文档生成带动图、开发与发布入口的 GitHub 首页。第二条命令检查文档和版本，执行本地回归测试、Release 构建、归档检查和 `ohpm prepublish`。完成后可在 `build/release/ark-crop-1.0.0.har` 取得发布文件。脚本不会上传文件、推送代码或创建标签。

需要单独排查构建或预校验问题时，可分别运行以下命令。

```bash
hvigorw --mode module -p product=default -p module=crop@default -p buildMode=release assembleHar --no-daemon
tar -tf crop/build/default/outputs/default/crop.har
ohpm prepublish ./crop/build/default/outputs/default/crop.har
```

`prepublish` 只校验客户端包内容，不检查发布码、私钥路径或仓库权限。开源 HAR 可能收到包含源代码的提示。详见 [华为 OHPM 预校验文档](https://developer.huawei.com/consumer/cn/doc/doccenter-deveco-studio/ide-hmos-ohpm-prepublish)。

在独立应用的模块目录放入 HAR 后运行 `ohpm install ./ark-crop-1.0.0.har`，用 README 的完整页面编译验证。仓库内 `entry` 默认引用 `file:../crop`，单独编译它不能覆盖 HAR 安装。另按 [真机自检说明](DEVELOPMENT.md) 验证导出和交互。

## 3. 提交发布

检查本次提交包含库源码、入口、示例、测试、说明和许可证。根目录的本地签名配置不进入 Git。可以给验证过的提交打 `v1.0.0` 标签，在 [GitHub Releases](https://github.com/kumaleap/ArkCrop/releases) 创建同名版本，使用更新日志作为说明，附上同一份 `ark-crop-1.0.0.har`。

需要提交中心仓时，按 [华为 OHPM 发布文档](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/ide-ohpm-publish/) 在中心仓账号中登记发布公钥，并在用户级 OHPM 配置中设置发布码和对应的私钥路径。发布凭据和应用调试签名分开管理，不要写进项目文件或共享脚本。

以下命令会向公共中心仓提交实际发布申请。核对账号、版本和包内容后再执行。

```bash
ohpm publish ./build/release/ark-crop-1.0.0.har --publish_registry https://ohpm.openharmony.cn/ohpm/
```

## 4. 审核通过后复验

在中心仓确认审核结果。用干净的应用模块验证线上安装，避免本地 HAR 或源码依赖影响结果。

```bash
ohpm info @ark/crop latest --registry https://ohpm.openharmony.cn/ohpm/
ohpm install @ark/crop@1.0.0 --registry https://ohpm.openharmony.cn/ohpm/
```

最后检查模块 README、作者链接和更新日志在中心仓能正常显示。确认可用后更新首页和包文档的安装提示。
