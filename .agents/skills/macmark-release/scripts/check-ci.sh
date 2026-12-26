#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."

tag=${1:?请提供本次版本标签 vX.Y.Z}
[[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "版本标签格式应为 vX.Y.Z" >&2; exit 1; }
commit=$(git rev-parse --verify "refs/tags/$tag^{commit}")
[[ "$commit" == "$(git rev-parse HEAD)" ]] || { echo "$tag 与当前提交不一致" >&2; exit 1; }

# Pushing main and the tag triggers two runs for the same SHA. Only the tag publishes.
run=$(gh run list --repo black-lattice/macmark --workflow release.yml --event push --commit "$commit" \
    --json headBranch,headSha,status,conclusion,url \
    --jq ".[] | select(.headBranch == \"$tag\" and .headSha == \"$commit\") | [.headBranch, .headSha, .status, .conclusion, .url] | @tsv")
if [[ -z "$run" ]]; then
    echo "暂未找到 $tag 对应提交 $commit 的发布任务" >&2
    exit 2
fi
printf '%s\n' "$run"
