#!/usr/bin/env bash
# Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
# Licensed under the PolyForm Noncommercial License 1.0.0.
# Commercial use is prohibited without separate written authorization.
# See LICENSE and COMMERCIAL.md in the repository root.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
cd "${REPO_ROOT}"

JOB="all"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --job)
      JOB="${2:-}"
      shift 2
      ;;
    *)
      echo "Usage: $0 [--job static|security|algo|all]" >&2
      exit 2
      ;;
  esac
done

case "${JOB}" in
  static|security|algo|all) ;;
  *)
    echo "Invalid --job value: ${JOB} (expected static|security|algo|all)" >&2
    exit 2
    ;;
esac

if command -v fvm >/dev/null 2>&1; then
  FLUTTER_CMD=(fvm flutter)
  DART_CMD=(fvm dart)
elif [[ "${CI:-}" == "true" ]] && command -v flutter >/dev/null 2>&1; then
  EXPECTED_FLUTTER="$(python3 -c "import json; print(json.load(open('.fvmrc', encoding='utf-8'))['flutter'])")"
  ACTUAL_FLUTTER="$(flutter --version --machine | python3 -c "import json,sys; print(json.load(sys.stdin)['frameworkVersion'])")"
  if [[ "${ACTUAL_FLUTTER}" != "${EXPECTED_FLUTTER}" ]]; then
    echo "Flutter version mismatch: expected ${EXPECTED_FLUTTER} from .fvmrc, got ${ACTUAL_FLUTTER}" >&2
    exit 1
  fi
  FLUTTER_CMD=(flutter)
  DART_CMD=(dart)
else
  echo "fvm is required locally (bare global flutter/dart is forbidden outside CI)." >&2
  exit 1
fi

run_static() {
  echo "==> Validate privacy_gate_policy.json and .github/workflows/ci.yml"
  python3 -c "import json; json.load(open('tool/ci/privacy_gate_policy.json', encoding='utf-8'))"
  python3 -c "import yaml; yaml.safe_load(open('.github/workflows/ci.yml', encoding='utf-8'))"
  echo "==> flutter analyze"
  "${FLUTTER_CMD[@]}" analyze
  echo "==> Gate 1 — architecture, security invariants, negative self-tests, i18n"
  "${FLUTTER_CMD[@]}" test test/architecture/ test/i18n/
  echo "==> Gate 4B — Privacy Gate v3 poisoned-fixture self-test"
  "${DART_CMD[@]}" run tool/ci/verify_release_artifacts.dart --self-test
}

run_security() {
  echo "==> Gate 2 — data, bridge, domain, security contracts"
  "${FLUTTER_CMD[@]}" test test/data/ test/bridge/ test/domain/ test/security/
  if [[ ! -f "test/web_runtime/critical_chain_web_contracts.test.mjs" ]]; then
    echo "Missing Gate 2C web contract suite: test/web_runtime/critical_chain_web_contracts.test.mjs" >&2
    exit 1
  fi
  echo "==> Gate 2C — Node web runtime contracts"
  node --test test/web_runtime/*.test.mjs
}

run_algo() {
  echo "==> Gate 3 — golden vector CLI (71 v1 vectors + constants)"
  "${DART_CMD[@]}" run test/algo/golden_vector_cli.dart
  echo "==> Gate 3B & 5A — core, algo, critical-chain integrity, stress probe, ppg, platform parity tests (includes C11 ASan/UBSan)"
  "${FLUTTER_CMD[@]}" test test/core/ test/algo/ test/stress/v4_1_stress_probe_test.dart test/platform/
}

echo "==> pub get"
"${FLUTTER_CMD[@]}" pub get

case "${JOB}" in
  static) run_static ;;
  security) run_security ;;
  algo) run_algo ;;
  all)
    run_static
    run_security
    run_algo
    ;;
esac

echo "PeriodIQ Quality Gate (${JOB}) PASSED."
