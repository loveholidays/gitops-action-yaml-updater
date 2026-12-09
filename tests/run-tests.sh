#!/bin/bash

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FIXTURES_DIR="${SCRIPT_DIR}/fixtures"
ENTRYPOINT="${SCRIPT_DIR}/../entrypoint.sh"
TEMP_DIR=$(mktemp -d)

echo "========================================="
echo "Running gitops-action-yaml-updater tests"
echo "========================================="
echo ""

TESTS_PASSED=0
TESTS_FAILED=0

# Function to run a test
run_test() {
  local test_name="$1"
  local mode="$2"
  local container_name="$3"
  local fixture_file="$4"
  local new_value="$5"
  local expected_pattern="$6"
  local env_name="${7:-}"

  echo "Running test: ${test_name}"

  # Copy fixture to temp directory
  local temp_file="${TEMP_DIR}/$(basename ${fixture_file})"
  cp "${fixture_file}" "${temp_file}"

  # Run the updater
  if [[ -n "${env_name}" ]]; then
    bash "${ENTRYPOINT}" "${mode}" "${container_name}" "${temp_file}" "" "${env_name}" "${new_value}" > /dev/null 2>&1 || {
      echo "  ❌ FAILED: Script execution failed"
      ((TESTS_FAILED+=1))
      return 1
    }
  else
    bash "${ENTRYPOINT}" "${mode}" "${container_name}" "${temp_file}" "${new_value}" "" "" > /dev/null 2>&1 || {
      echo "  ❌ FAILED: Script execution failed"
      ((TESTS_FAILED+=1))
      return 1
    }
  fi

  # Verify the result
  if grep -q "${expected_pattern}" "${temp_file}"; then
    echo "  ✅ PASSED"
    ((TESTS_PASSED+=1))
  else
    echo "  ❌ FAILED: Expected pattern '${expected_pattern}' not found"
    echo "  File contents:"
    cat "${temp_file}"
    ((TESTS_FAILED+=1))
    return 1
  fi
}

run_failure_test() {
  local test_name="$1"
  local mode="$2"
  local container_name="$3"
  local fixture_file="$4"
  local new_value="$5"
  local expected_error="$6"
  local temp_file="${TEMP_DIR}/$(basename ${fixture_file})"
  local output

  echo "Running test: ${test_name}"
  cp "${fixture_file}" "${temp_file}"

  if output=$(bash "${ENTRYPOINT}" "${mode}" "${container_name}" "${temp_file}" "${new_value}" "" "" 2>&1); then
    echo "  ❌ FAILED: Script execution succeeded"
    ((TESTS_FAILED+=1))
    return 1
  elif [[ "${output}" == *"${expected_error}"* ]]; then
    echo "  ✅ PASSED"
    ((TESTS_PASSED+=1))
  else
    echo "  ❌ FAILED: Expected error '${expected_error}' not found"
    echo "  Output: ${output}"
    ((TESTS_FAILED+=1))
    return 1
  fi
}

assert_yaml_value() {
  local file="$1"
  local expression="$2"
  local expected_value="$3"
  local actual_value

  actual_value=$(yq4 "${expression}" "${file}")
  if [[ "${actual_value}" == "${expected_value}" ]]; then
    echo "  ✅ PASSED: ${expression} is ${expected_value}"
    ((TESTS_PASSED+=1))
  else
    echo "  ❌ FAILED: Expected ${expression} to be ${expected_value}, got ${actual_value}"
    ((TESTS_FAILED+=1))
    return 1
  fi
}

# Test 1: IMAGE_TAG mode - Deployment with single container
run_test \
  "IMAGE_TAG: Update Deployment single container" \
  "IMAGE_TAG" \
  "test-app" \
  "${FIXTURES_DIR}/deployment-single-container.yaml" \
  "v2.0.0" \
  "image: eu.gcr.io/test/test-app:v2.0.0"

# Test 2: IMAGE_TAG mode - Deployment with multiple containers (first container)
run_test \
  "IMAGE_TAG: Update Deployment multi-container (api)" \
  "IMAGE_TAG" \
  "api" \
  "${FIXTURES_DIR}/deployment-multi-container.yaml" \
  "v2.0.0" \
  "image: eu.gcr.io/test/api:v2.0.0"
assert_yaml_value "${TEMP_DIR}/deployment-multi-container.yaml" '.spec.template.spec.containers[1].image' 'eu.gcr.io/test/ui:v1.0.0'

# Test 3: IMAGE_TAG mode - Deployment with multiple containers (second container)
run_test \
  "IMAGE_TAG: Update Deployment multi-container (ui)" \
  "IMAGE_TAG" \
  "ui" \
  "${FIXTURES_DIR}/deployment-multi-container.yaml" \
  "v3.0.0" \
  "image: eu.gcr.io/test/ui:v3.0.0"

# Test 4: IMAGE_TAG mode - CronJob
run_test \
  "IMAGE_TAG: Update CronJob" \
  "IMAGE_TAG" \
  "test-cronjob" \
  "${FIXTURES_DIR}/cronjob.yaml" \
  "v2.0.0" \
  "image: eu.gcr.io/test/cronjob:v2.0.0"

# Test 5: IMAGE_TAG mode - StatefulSet
run_test \
  "IMAGE_TAG: Update StatefulSet" \
  "IMAGE_TAG" \
  "test-app" \
  "${FIXTURES_DIR}/statefulset.yaml" \
  "v2.0.0" \
  "image: eu.gcr.io/test/test-app:v2.0.0"

# Test 6: ENV_VAR mode - StatefulSet
run_test \
  "ENV_VAR: Update environment variable" \
  "ENV_VAR" \
  "test-app" \
  "${FIXTURES_DIR}/statefulset.yaml" \
  "staging" \
  "value: staging" \
  "ENVIRONMENT"
assert_yaml_value "${TEMP_DIR}/statefulset.yaml" '.spec.template.spec.containers[0].image' 'eu.gcr.io/test/test-app:v1.0.0'
assert_yaml_value "${TEMP_DIR}/statefulset.yaml" '.spec.serviceName' 'test-service'
assert_yaml_value "${TEMP_DIR}/statefulset.yaml" '.spec.template.spec.containers[0].env[1].value' 'production'
if bash "${ENTRYPOINT}" ENV_VAR test-app "${TEMP_DIR}/statefulset.yaml" "" TOKEN plaintext; then
  echo "Expected the updater to reject a manifest secret reference" >&2
  exit 1
fi
assert_yaml_value "${TEMP_DIR}/statefulset.yaml" '.spec.template.spec.containers[0].env[2].valueFrom.secretKeyRef.key' 'token'

# Test 7: HELM_VALUES mode - Single container (default)
run_test \
  "HELM_VALUES: Update default container" \
  "HELM_VALUES" \
  "test-app" \
  "${FIXTURES_DIR}/helm-values-single-container.yaml" \
  "v2.0.0" \
  "tag: v2.0.0"

# Test 8: HELM_VALUES mode - Multi-container (default container)
run_test \
  "HELM_VALUES: Update multi-container default (api)" \
  "HELM_VALUES" \
  "api" \
  "${FIXTURES_DIR}/helm-values-multi-container.yaml" \
  "v2.0.0" \
  "tag: v2.0.0"
assert_yaml_value "${TEMP_DIR}/helm-values-multi-container.yaml" '.image.tag' 'v2.0.0'
assert_yaml_value "${TEMP_DIR}/helm-values-multi-container.yaml" '.containers.ui.image.tag' 'v1.0.0'

# Test 9: HELM_VALUES mode - Multi-container (additional container) - THE BUG FIX TEST
run_test \
  "HELM_VALUES: Update multi-container additional (ui)" \
  "HELM_VALUES" \
  "ui" \
  "${FIXTURES_DIR}/helm-values-multi-container.yaml" \
  "v3.0.0" \
  "tag: v3.0.0"
assert_yaml_value "${TEMP_DIR}/helm-values-multi-container.yaml" '.containers.ui.image.tag' 'v3.0.0'
assert_yaml_value "${TEMP_DIR}/helm-values-multi-container.yaml" '.image.tag' 'v1.0.0'

# Test 10: HELM_VALUES mode - named raw image must not update a different image
run_test \
  "HELM_VALUES: Update only matching raw image name" \
  "HELM_VALUES" \
  "load-test-tools" \
  "${FIXTURES_DIR}/helm-values-raw-images.yaml" \
  "prod-new" \
  "image: eu.gcr.io/test/load-test-tools:prod-new"
assert_yaml_value "${TEMP_DIR}/helm-values-raw-images.yaml" '.cronJobs.owlbot.initContainers[0].image' 'eu.gcr.io/test/load-test-tools:prod-new'
assert_yaml_value "${TEMP_DIR}/helm-values-raw-images.yaml" '.cronJobs.owlbot.initContainers[1].image' 'eu.gcr.io/test/load-test-tools:prod-new'
assert_yaml_value "${TEMP_DIR}/helm-values-raw-images.yaml" '.cronJobs.owlbot.image.tag' 'shared-old-tag'
assert_yaml_value "${TEMP_DIR}/helm-values-raw-images.yaml" '.cronJobs.owlbot-babs.image.tag' 'shared-old-tag'

# Test 11: HELM_VALUES mode - structured default image without containerName
run_test \
  "HELM_VALUES: Update default structured image without containerName" \
  "HELM_VALUES" \
  "avocado" \
  "${FIXTURES_DIR}/helm-values-structured-images.yaml" \
  "prod-new" \
  "tag: prod-new"
assert_yaml_value "${TEMP_DIR}/helm-values-structured-images.yaml" '.image.tag' 'prod-new'
assert_yaml_value "${TEMP_DIR}/helm-values-structured-images.yaml" '.cronJobs.cleanup.image.tag' 'prod-old'
assert_yaml_value "${TEMP_DIR}/helm-values-structured-images.yaml" '.cronJobs.raw-helper.image' 'eu.gcr.io/loveholidays-ci-cd/load-test-tools:prod-old'

# Test 12: HELM_VALUES mode - top-level image tag without repository
run_test \
  "HELM_VALUES: Update default image tag without repository" \
  "HELM_VALUES" \
  "boost-dashboard" \
  "${FIXTURES_DIR}/helm-values-image-tag-only.yaml" \
  "prod-new" \
  "tag: prod-new"
assert_yaml_value "${TEMP_DIR}/helm-values-image-tag-only.yaml" '.image.tag' 'prod-new'
assert_yaml_value "${TEMP_DIR}/helm-values-image-tag-only.yaml" '.cronJobs.cleanup.image.tag' 'prod-old'

# Test 13: HELM_VALUES mode - one nested image tag with a shared image repository
run_test \
  "HELM_VALUES: Update only nested structured image without containerName" \
  "HELM_VALUES" \
  "hce-automated-updates" \
  "${FIXTURES_DIR}/helm-values-single-nested-image.yaml" \
  "prod-new" \
  "tag: prod-new"
assert_yaml_value "${TEMP_DIR}/helm-values-single-nested-image.yaml" '.cronJobs.hce-automated-updates-processor.image.tag' 'prod-new'

# Test 14: HELM_VALUES mode - nested image tags sharing one repository
run_test \
  "HELM_VALUES: Update nested structured images with one shared repository" \
  "HELM_VALUES" \
  "hotel-content-enhancer-distance-job" \
  "${FIXTURES_DIR}/helm-values-shared-nested-images.yaml" \
  "prod-new" \
  "tag: prod-new"
assert_yaml_value "${TEMP_DIR}/helm-values-shared-nested-images.yaml" '.cronJobs.hce-distance-calculator.image.tag' 'prod-new'
assert_yaml_value "${TEMP_DIR}/helm-values-shared-nested-images.yaml" '.cronJobs.hce-distance-beach-calculator.image.tag' 'prod-new'
assert_yaml_value "${TEMP_DIR}/helm-values-shared-nested-images.yaml" '.cronJobs.hce-distance-airport-calculator.image.tag' 'prod-new'

# Test 15: HELM_VALUES mode - distinct nested repositories remain ambiguous
run_failure_test \
  "HELM_VALUES: Reject nested structured images with distinct repositories" \
  "HELM_VALUES" \
  "unknown-workload" \
  "${FIXTURES_DIR}/helm-values-ambiguous-nested-images.yaml" \
  "prod-new" \
  "structured image tags are ambiguous"

run_test \
  "HELM_VALUES: Prefer matching nested image over default image" \
  "HELM_VALUES" \
  "worker-app" \
  "${FIXTURES_DIR}/helm-values-multi-container-without-container-name.yaml" \
  "worker-new" \
  "tag: worker-new"
assert_yaml_value "${TEMP_DIR}/helm-values-multi-container-without-container-name.yaml" '.containers.worker.image.tag' 'worker-new'
assert_yaml_value "${TEMP_DIR}/helm-values-multi-container-without-container-name.yaml" '.image.tag' 'default-old'
assert_yaml_value "${TEMP_DIR}/helm-values-multi-container-without-container-name.yaml" '.containers.default-helper.image.tag' 'default-old'
assert_yaml_value "${TEMP_DIR}/helm-values-multi-container-without-container-name.yaml" '.containers.other-worker.image.tag' 'other-worker-old'

helm_env_values="${TEMP_DIR}/helm-values-code-location.yaml"
cp "${FIXTURES_DIR}/helm-values-code-location.yaml" "${helm_env_values}"
bash "${ENTRYPOINT}" ENV_VAR code-location "${helm_env_values}" "" MCP_EVAL_IMAGE 'registry.example/mcp-evaluator:new'
assert_yaml_value "${helm_env_values}" '.env.MCP_EVAL_IMAGE' 'registry.example/mcp-evaluator:new'
assert_yaml_value "${helm_env_values}" '.env.OTHER_IMAGE' 'registry.example/mcp-evaluator:old'
assert_yaml_value "${helm_env_values}" '.image.tag' 'code-location-old'
bash "${ENTRYPOINT}" ENV_VAR code-location "${helm_env_values}" "" FEATURE_FLAG false
assert_yaml_value "${helm_env_values}" '.env.FEATURE_FLAG | tag' '!!str'
assert_yaml_value "${helm_env_values}" '.env.FEATURE_FLAG' 'false'
bash "${ENTRYPOINT}" ENV_VAR code-location "${helm_env_values}" "" FEATURE_FLAG ""
assert_yaml_value "${helm_env_values}" '.env.FEATURE_FLAG' ''
if bash "${ENTRYPOINT}" ENV_VAR code-location "${helm_env_values}" "" SLACK_BOT_TOKEN plaintext; then
  echo "Expected the updater to reject a structured environment variable" >&2
  exit 1
fi
assert_yaml_value "${helm_env_values}" '.env.SLACK_BOT_TOKEN.valueFrom.secretKeyRef.key' 'slack_bot_token'
helm_env_overlay="${TEMP_DIR}/helm-env-overlay.yaml"
printf 'image:\n  tag: code-location-old\n' > "${helm_env_overlay}"
literal_value='$(DO_NOT_EXPAND) & [two words] # literal'
bash "${ENTRYPOINT}" ENV_VAR code-location "${helm_env_overlay}" "" EXTRA_CONFIG "${literal_value}"
assert_yaml_value "${helm_env_overlay}" '.env.EXTRA_CONFIG' "${literal_value}"
assert_yaml_value "${helm_env_overlay}" '.image.tag' 'code-location-old'
printf 'env: false\n' > "${helm_env_overlay}"
if bash "${ENTRYPOINT}" ENV_VAR code-location "${helm_env_overlay}" "" EXTRA_CONFIG value; then
  echo "Expected the updater to reject a non-map env field" >&2
  exit 1
fi
assert_yaml_value "${helm_env_overlay}" '.env | type' '!!bool'

cp "${FIXTURES_DIR}/cronjob.yaml" "${TEMP_DIR}/unsupported-env.yaml"
if bash "${ENTRYPOINT}" ENV_VAR test-cronjob "${TEMP_DIR}/unsupported-env.yaml" "" ENVIRONMENT changed; then
  echo "Expected ENV_VAR to reject an unsupported Kubernetes kind" >&2
  exit 1
fi
cmp "${FIXTURES_DIR}/cronjob.yaml" "${TEMP_DIR}/unsupported-env.yaml"

mkdir -p "${TEMP_DIR}/kustomize"
cp "${FIXTURES_DIR}/kustomization.yaml" "${TEMP_DIR}/kustomize/kustomization.yaml"
cp "${FIXTURES_DIR}/deployment-single-container.yaml" "${TEMP_DIR}/kustomize/deployment-single-container.yaml"
bash "${ENTRYPOINT}" IMAGE_TAG test-app "${TEMP_DIR}/kustomize/kustomization.yaml" v2.0.0 "" ""
assert_yaml_value "${TEMP_DIR}/kustomize/kustomization.yaml" '.images[0].newTag' 'v2.0.0'
kustomize build "${TEMP_DIR}/kustomize" > "${TEMP_DIR}/rendered.yaml"
assert_yaml_value "${TEMP_DIR}/rendered.yaml" '.spec.template.spec.containers[0].image' 'eu.gcr.io/test/test-app:v2.0.0'

echo ""
echo "========================================="
echo "Test Results"
echo "========================================="
echo "Passed: ${TESTS_PASSED}"
echo "Failed: ${TESTS_FAILED}"
echo ""

# Cleanup
rm -rf "${TEMP_DIR}"

if [[ ${TESTS_FAILED} -gt 0 ]]; then
  exit 1
fi

echo "All tests passed! ✅"
