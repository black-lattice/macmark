---
name: macmark-release
description: "用于 MacMark 功能开发、优化或修复后的版本发布，以及用户明确要求的 MacMark 发版。同步 main，验证改动，更新版本和说明，推送提交与标签，确认 GitHub 发布 CI 已触发。"
---

# MacMark 开发与发布

仅用于 `black-lattice/macmark`。遵循仓库根目录 `AGENTS.md` 和用户当次要求。整项开发完成后发一次版，未完成的中间步骤、纯查询和单独维护文档不触发发布。

## 同步与开发

1. 从仓库根目录执行 `git status -sb`，核对 `git remote get-url --push origin` 指向目标仓库。执行 `git fetch --tags origin main`。在 `main` 上用 `git pull --ff-only origin main` 同步，保护已有本地改动。分支分叉、存在无关的待推送提交或冲突时先厘清范围，避免强推或覆盖他人工作。
2. 完成用户要求的改动，补充针对性的测试和必要的使用说明。在有图形会话的 macOS 上运行 `bash .agents/skills/macmark-release/scripts/local-tests.sh`。它按 `.github/workflows/release.yml` 的配置调用 `scripts/test.sh`，通过独立的测试剪贴板保护用户当前复制的内容。另行验证本次受影响的实际行为。

## 准备版本

1. 核对 `Resources/Info.plist` 和最新远端版本。用户指定版本时优先采用，否则默认将 `CFBundleShortVersionString` 的补丁号加一。将 `CFBundleVersion` 的整数构建号加一。重试同一版本时复用已准备的版本和提交。
2. 用本次面向用户的中文更新说明替换 `RELEASE_NOTES.md`，首行严格写成 `## vX.Y.Z`，与版本标签一致。运行 `bash scripts/build.sh`，核对 `dist/MacMark.app` 的版本、构建号、双架构和签名。保留用户正在使用的应用。
3. 检查 `git diff` 和暂存区，只显式暂存本次工作与版本文件。运行 `git diff --cached --check`。测试或构建未通过时先定位并修复，未确认完成前不发布。

## 发布与确认

用下列命令从版本文件取得标签，检查说明和远端最新状态。

```bash
version=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
tag="v$version"
test "$(head -n 1 RELEASE_NOTES.md)" = "## $tag"
git fetch --tags origin main
git status -sb
git tag --list "$tag"
```

确认当前是已同步的 `main`、暂存范围正确且新标签尚未占用。将提交信息中的摘要换成本次变更。若远端有新提交，先整合并重新验证。

```bash
git commit -m "本次变更摘要，发布 MacMark $version"
git tag -a "$tag" -m "发布 MacMark $version"
git push --atomic origin main "refs/tags/$tag"
bash .agents/skills/macmark-release/scripts/check-ci.sh "$tag"
```

若 SSH 推送因账号无写权限被拒绝，用 `gh repo view black-lattice/macmark --json viewerPermission` 核实当前 GitHub CLI 账号的权限。确认目标仓库和账号正确、有写权限且远端尚未收到本次推送时，可对同一提交和标签改用一次性 HTTPS 推送，保留原有 SSH、远端和全局凭据配置。

```bash
git -c credential.helper= -c 'credential.helper=!gh auth git-credential' push --atomic https://github.com/black-lattice/macmark.git main "refs/tags/$tag"
git fetch origin main
bash .agents/skills/macmark-release/scripts/check-ci.sh "$tag"
```

脚本只查询当前提交对应的标签发布任务。若暂未出现，短暂重查。推送结果不明确时先核对远端分支和标签指向，相同提交继续查 CI，标签已指向其他提交时停止并报告冲突。不要覆盖已发布标签、重复发版或用普通分支任务代替标签任务。

查到对应运行后，报告版本、提交、验证结果、CI 链接和当前状态即可。除非用户另有要求，不等待构建结束。安装包、Sparkle 更新签名和 GitHub Release 由标签工作流完成，用户手动更新本机应用。
