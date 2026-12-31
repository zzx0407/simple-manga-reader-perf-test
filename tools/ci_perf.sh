#!/bin/bash
set -uo pipefail

ROOT="$(pwd)"
TRIGGER="$ROOT/.perf-trigger"
WORK="$(mktemp -d /tmp/perf-work.XXXXXX)"
ZIPFILE="$WORK/source.zip"
SRC="$WORK/src"
mkdir -p "$SRC" "$ROOT/perf"

if [ ! -f "$TRIGGER" ]; then
  echo "missing .perf-trigger"
  exit 1
fi

LABEL="$(python3 - "$TRIGGER" <<'PY'
import json,sys
with open(sys.argv[1]) as f: data=json.load(f)
print(data.get('label','run'))
PY
)"
URL="$(python3 - "$TRIGGER" <<'PY'
import json,sys
with open(sys.argv[1]) as f: data=json.load(f)
print(data.get('url',''))
PY
)"
BUILD_IPA="$(python3 - "$TRIGGER" <<'PY'
import json,sys
with open(sys.argv[1]) as f: data=json.load(f)
print('1' if data.get('build_ipa') else '0')
PY
)"

echo "LABEL=$LABEL"
echo "BUILD_IPA=$BUILD_IPA"

stage() { echo "==== PERF_STAGE $(date -u '+%H:%M:%S') $* ===="; }
stage "trigger parsed"

# 记录测试/构建各阶段状态
RESULT_FILE="$ROOT/perf/${LABEL}.json"
FAIL_FILE="$ROOT/perf/failure-${LABEL}.txt"
rm -f "$RESULT_FILE" "$FAIL_FILE"

finish_and_push() {
  local rc="$1"
  cd "$ROOT" || exit "$rc"
  git config user.name "github-actions[bot]"
  git config user.email "41898282+github-actions[bot]@users.noreply.github.com"
  # 不把构建产物提交回仓库；同时清理以前误提交的 DerivedData
  rm -rf build-release Payload
  git rm -r --cached -q build-test 2>/dev/null || true
  git rm -r --cached -q build-release 2>/dev/null || true
  git add -A -- . ':(exclude).github' ':(exclude).perf-trigger' 2>/dev/null || git add -A
  if ! git diff --cached --quiet; then
    git commit -m "perf-ci: ${LABEL} [skip ci]" || true
    if ! git push origin HEAD:main; then
      git fetch origin main || true
      git rebase origin/main || true
      git push origin HEAD:main || true
    fi
  fi
  exit "$rc"
}

# 1) 可选：下载并同步源码快照。仓库已包含当前源码时 URL 留空，直接使用签出的代码。
stage "source snapshot"
if [ -n "$URL" ]; then
  if ! curl -fsSL --retry 5 --retry-all-errors --retry-delay 3 "$URL" -o "$ZIPFILE"; then
    echo "source download failed" > "$FAIL_FILE"
    finish_and_push 1
  fi
  if ! unzip -q "$ZIPFILE" -d "$SRC"; then
    echo "source unzip failed" > "$FAIL_FILE"
    finish_and_push 1
  fi

  # 如果 zip 只有一个顶层目录，进入该目录
  TOP_DIR="$SRC"
  if [ "$(find "$SRC" -mindepth 1 -maxdepth 1 | wc -l | tr -d ' ')" = "1" ] && [ -d "$(find "$SRC" -mindepth 1 -maxdepth 1 | head -1)" ]; then
    FIRST="$(find "$SRC" -mindepth 1 -maxdepth 1 | head -1)"
    if [ ! -f "$FIRST/project.yml" ]; then
      TOP_DIR="$FIRST"
    fi
  fi

  rsync -a --delete \
    --exclude '.github' --exclude '.perf-trigger' --exclude 'perf' --exclude '.git' \
    "$TOP_DIR/" "$ROOT/" || {
      tail -200 "$WORK/rsync.log" 2>/dev/null > "$FAIL_FILE" || echo "rsync failed" > "$FAIL_FILE"
      finish_and_push 1
    }
else
  echo "using source tree checked out from repository"
fi

# 2) 生成图标与 Xcode 工程
stage "generate icon"
if ! python3 tools/make_icon.py SimpleMangaReader/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png > "$WORK/icon.log" 2>&1; then
  tail -100 "$WORK/icon.log" > "$FAIL_FILE"
  finish_and_push 1
fi

stage "xcodegen generate"
if ! xcodegen generate > "$WORK/xcodegen.log" 2>&1; then
  tail -100 "$WORK/xcodegen.log" > "$FAIL_FILE"
  finish_and_push 1
fi

# 3) 运行性能测试（iOS Simulator）
xcrun simctl list devices available -j > "$WORK/simctl-devices.json" 2> "$WORK/simctl.err" || true
xcrun simctl list runtimes -j > "$WORK/simctl-runtimes.json" 2>> "$WORK/simctl.err" || true
xcrun simctl list devicetypes -j > "$WORK/simctl-devicetypes.json" 2>> "$WORK/simctl.err" || true
UDID="$(python3 - "$WORK/simctl-devices.json" <<'PY'
import json,sys
try:
    data=json.load(open(sys.argv[1]))
except Exception:
    print(''); raise SystemExit
cands=[]
for runtime, devices in data.get('devices',{}).items():
    if 'iOS' not in runtime: continue
    for d in devices:
        if d.get('isAvailable') and 'iPhone' in d.get('name',''):
            cands.append((runtime, d['udid'], d['name']))
if not cands:
    print('')
else:
    cands.sort(key=lambda x: (0 if 'Pro' in x[2] else 1, x[0]))
    print(cands[0][1])
PY
)"
if [ -z "$UDID" ]; then
  # 如果 runner 上没有预建设备，则用可用 runtime + iPhone 设备类型创建一个
  CREATED="$(python3 - "$WORK/simctl-runtimes.json" "$WORK/simctl-devicetypes.json" <<'PY'
import json,sys
try:
    runtimes=json.load(open(sys.argv[1])).get('runtimes',[])
    devtypes=json.load(open(sys.argv[2])).get('devicetypes',[])
except Exception:
    print(''); raise SystemExit
rt=[r for r in runtimes if r.get('isAvailable') and 'iOS' in (r.get('name','')+r.get('identifier',''))]
rt.sort(key=lambda r: tuple(int(x) for x in r.get('version','0').split('.') if x.isdigit()), reverse=True)
dt=[d for d in devtypes if 'iPhone' in d.get('name','')]
dt.sort(key=lambda d: (0 if 'Pro' in d.get('name','') else 1, d.get('name','')))
if not rt or not dt:
    print(''); raise SystemExit
print(rt[0]['identifier'] + '|' + dt[0]['identifier'])
PY
)"
  if [ -n "$CREATED" ]; then
    RT="${CREATED%%|*}"
    DT="${CREATED#*|}"
    UDID="$(xcrun simctl create "Perf iPhone" "$DT" "$RT" 2>> "$WORK/simctl.err" || true)"
  fi
  if [ -z "$UDID" ]; then
    {
      echo "no available iPhone simulator"
      echo "--- xcodebuild -version ---"; xcodebuild -version || true
      echo "--- xcode-select -p ---"; xcode-select -p || true
      echo "--- simctl err ---"; cat "$WORK/simctl.err" || true
      echo "--- simctl runtimes ---"; cat "$WORK/simctl-runtimes.json" || true
      echo "--- simctl devicetypes ---"; cat "$WORK/simctl-devicetypes.json" || true
      echo "--- simctl devices ---"; cat "$WORK/simctl-devices.json" || true
    } > "$FAIL_FILE"
    finish_and_push 1
  fi
fi
echo "SIMULATOR_UDID=$UDID"
stage "xcodebuild test start"

xcodebuild test \
  -project SimpleMangaReader.xcodeproj \
  -scheme PerfTests \
  -configuration Release \
  -destination "platform=iOS Simulator,id=$UDID" \
  -derivedDataPath build-test \
  CODE_SIGNING_ALLOWED=NO \
  2>&1 | tee "$WORK/test.log"
TEST_RC=${PIPESTATUS[0]}
stage "xcodebuild test finished rc=$TEST_RC"

if [ "$TEST_RC" -ne 0 ]; then
  {
    echo "xcodebuild test failed (rc=$TEST_RC)"
    echo "--- test.log tail ---"
    tail -300 "$WORK/test.log"
  } > "$FAIL_FILE"
  finish_and_push 1
fi

# 提取 PERF_JSON_BEGIN / END 之间的 JSON，包装成结果文件
python3 - "$WORK/test.log" "$RESULT_FILE" "$LABEL" <<'PY'
import json, re, sys, datetime
log_path, out_path, label = sys.argv[1], sys.argv[2], sys.argv[3]
text = open(log_path, errors='replace').read()
m = re.search(r'PERF_JSON_BEGIN\s*(\{.*?\})\s*PERF_JSON_END', text, re.S)
if not m:
    raise SystemExit('no PERF_JSON block in test log')
payload = json.loads(m.group(1))
payload['label'] = label
payload['generated_at'] = datetime.datetime.now(datetime.timezone.utc).isoformat()
with open(out_path, 'w') as f:
    json.dump(payload, f, indent=2, ensure_ascii=False, sort_keys=True)
print(json.dumps(payload, indent=2, ensure_ascii=False))
PY
PARSE_RC=$?
if [ "$PARSE_RC" -ne 0 ]; then
  {
    echo "failed to parse benchmark JSON"
    echo "--- test.log tail ---"
    tail -300 "$WORK/test.log"
  } > "$FAIL_FILE"
  finish_and_push 1
fi

# 4) 可选：构建未签名 IPA 并发布到测试仓库 Release
if [ "$BUILD_IPA" = "1" ]; then
  stage "xcodebuild release build start"
  xcodebuild \
    -project SimpleMangaReader.xcodeproj \
    -scheme SimpleMangaReader \
    -configuration Release \
    -sdk iphoneos \
    -destination 'generic/platform=iOS' \
    -derivedDataPath build-release \
    CODE_SIGN_IDENTITY="" \
    CODE_SIGNING_REQUIRED=NO \
    CODE_SIGNING_ALLOWED=NO \
    build 2>&1 | tee "$WORK/build.log"
  BUILD_RC=${PIPESTATUS[0]}
  stage "xcodebuild release build finished rc=$BUILD_RC"
  if [ "$BUILD_RC" -ne 0 ]; then
    {
      echo "xcodebuild release failed (rc=$BUILD_RC)"
      echo "--- build.log tail ---"
      tail -300 "$WORK/build.log"
    } > "$FAIL_FILE"
    finish_and_push 1
  fi
  stage "package unsigned IPA"
  rm -rf Payload SimpleMangaReader-unsigned.ipa
  mkdir -p Payload
  cp -R build-release/Build/Products/Release-iphoneos/SimpleMangaReader.app Payload/
  zip -qr SimpleMangaReader-unsigned.ipa Payload
  ls -lh SimpleMangaReader-unsigned.ipa
  if command -v gh >/dev/null 2>&1 && [ -n "${GH_TOKEN:-}" ]; then
    TAG="perf-${LABEL}"
    TITLE="简易阅读测试版 v3.4.0（${LABEL}）"
    NOTES="$(printf '%s\n' \
      "简易阅读测试版 v3.4.0（${LABEL}）" \
      "" \
      "基于 v3.4.0 界面个性化与动效改动构建的未签名测试包，Bundle ID：com.zzx.simplemangareader.perftest，可与正式版 v3.2.0 并行安装。" \
      "" \
      "本版主要改动：" \
      "- 新增六套主题色、三种外观模式、两种书库布局" \
      "- 新增书库概览头部、最近阅读卡片、四种阅读画布与多项界面动效" \
      "- 新增平滑翻页开关，并支持一键关闭动态效果" \
      "- 优化按钮切换、筛选、书库模式切换和弹出动画的流畅度" \
      "" \
      "安装说明：" \
      "- 系统要求 iOS 17.0 及以上" \
      "- 本包未签名，需使用 AltStore、SideStore 或 Sideloadly 等工具自签安装")"
    if gh release view "$TAG" >/dev/null 2>&1; then
      {
        gh release edit "$TAG" --title "$TITLE" --notes "$NOTES" &&
        gh release upload "$TAG" SimpleMangaReader-unsigned.ipa --clobber
      } > "$WORK/release.log" 2>&1 || {
        tail -100 "$WORK/release.log" > "$FAIL_FILE"
        finish_and_push 1
      }
    else
      gh release create "$TAG" SimpleMangaReader-unsigned.ipa \
        --title "$TITLE" \
        --notes "$NOTES" > "$WORK/release.log" 2>&1 || {
          tail -100 "$WORK/release.log" > "$FAIL_FILE"
          finish_and_push 1
        }
    fi
  fi
fi

finish_and_push 0