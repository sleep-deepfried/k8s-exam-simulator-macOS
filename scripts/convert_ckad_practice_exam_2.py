#!/usr/bin/env python3
"""Convert legacy ckad-practice-exam-2 array JSON to app exam schema (schemaVersion + paper + questions)."""
from __future__ import annotations

import json
import re
import sys
import uuid
from pathlib import Path


def fixed_uuid(n: int) -> str:
    ns = uuid.UUID("6ba7b810-9dad-11d1-80b4-00c04fd430c8")
    return str(uuid.uuid5(ns, f"ckad-practice-exam-2:q{n}"))


DOMAINS: dict[int, str] = {
    1: "applicationDesignAndBuild",
    2: "applicationDesignAndBuild",
    3: "applicationDeployment",
    4: "configEnvSecurity",
    5: "observabilityAndMaintenance",
    6: "servicesAndNetworking",
    7: "configEnvSecurity",
    8: "applicationDeployment",
    9: "observabilityAndMaintenance",
    10: "servicesAndNetworking",
    11: "configEnvSecurity",
    12: "applicationDesignAndBuild",
    13: "applicationDeployment",
    14: "applicationDesignAndBuild",
    15: "applicationDeployment",
    16: "observabilityAndMaintenance",
    17: "applicationDesignAndBuild",
    18: "applicationDesignAndBuild",
    19: "observabilityAndMaintenance",
    20: "configEnvSecurity",
}

NS: dict[int, str] = {
    1: "core-concepts",
    2: "multi-container",
    3: "pod-design",
    4: "configuration",
    5: "observability",
    6: "services",
    7: "state",
    8: "pod-design",
    9: "troubleshooting",
    10: "networking",
    11: "security",
    12: "default",
    13: "jobs",
    14: "init-containers",
    15: "helm-basics",
    16: "health-checks",
    17: "pod-lifecycle",
    18: "crd-demo",
    19: "custom-columns-demo",
    20: "pod-configuration",
}

VERIFY: dict[int, str] = {
    1: "kubectl get pod nginx-pod -n core-concepts",
    2: "kubectl get pod multi-container-pod -n multi-container",
    3: "kubectl get deployment frontend -n pod-design\nkubectl get svc frontend-svc -n pod-design",
    4: "kubectl get configmap app-config -n configuration\nkubectl get secret app-secret -n configuration",
    5: "kubectl get pod probes-pod -n observability",
    6: "kubectl get deployment web-app -n services",
    7: "kubectl get pvc db-pvc -n state",
    8: "kubectl get cronjob backup-job -n pod-design",
    9: "kubectl get deployment broken-deployment -n troubleshooting",
    10: "kubectl get networkpolicy db-network-policy -n networking",
    11: "kubectl get pod secure-app -n security",
    12: "docker ps --filter name=my-web --format '{{.Names}}'",
    13: "kubectl get job data-processor -n jobs",
    14: "kubectl get pod app-with-init -n init-containers",
    15: "kubectl get pods -n helm-basics",
    16: "kubectl get pod health-check-pod -n health-checks",
    17: "kubectl get pod lifecycle-pod -n pod-lifecycle",
    18: "kubectl get application my-app -n crd-demo",
    19: "kubectl get ns custom-columns-demo",
    20: "kubectl get pod config-pod -n pod-configuration",
}

CHECK_CMD: dict[int, str] = {
    1: "kubectl get pod nginx-pod -n core-concepts",
    2: "kubectl get pod multi-container-pod -n multi-container",
    3: "kubectl get deployment frontend -n pod-design",
    4: "kubectl get configmap app-config -n configuration",
    5: "kubectl get pod probes-pod -n observability",
    6: "kubectl get svc web-svc-cluster -n services",
    7: "kubectl get pvc db-pvc -n state",
    8: "kubectl get cronjob backup-job -n pod-design",
    9: "kubectl get deployment broken-deployment -n troubleshooting",
    10: "kubectl get networkpolicy db-network-policy -n networking",
    11: "kubectl get pod secure-app -n security",
    13: "kubectl get job data-processor -n jobs",
    14: "kubectl get pod app-with-init -n init-containers",
    15: "kubectl get pods -n helm-basics",
    16: "kubectl get pod health-check-pod -n health-checks",
    17: "kubectl get pod lifecycle-pod -n pod-lifecycle",
    18: "kubectl get crd applications.training.ckad.io",
    19: "kubectl get ns custom-columns-demo",
    20: "kubectl get pod config-pod -n pod-configuration",
}

HINTS: dict[int, str] = {
    1: "Create the namespace first, then the pod with the required labels.",
    2: "Use an emptyDir volume shared by two containers.",
    3: "Apply Namespace, Deployment, and Service in one manifest or separate commands.",
    4: "Use kubectl create configmap/secret or manifests; mount the secret as a volume.",
    5: "Define resources.requests/limits and httpGet probes on the container.",
    6: "One Deployment; three Service objects with different types.",
    7: "PV is cluster-scoped; PVC and Pod live in namespace state.",
    8: "CronJob uses batch/v1; schedule uses standard cron syntax.",
    9: "If nothing exists yet, create a deliberately broken Deployment first, then fix it. "
    "Check image name, resource requests, and NetworkPolicies.",
    10: "NetworkPolicy selects the DB pod; restrict ingress and egress per spec.",
    11: "Pod and container securityContext: runAsNonRoot, drop capabilities, readOnlyRootFilesystem.",
    12: "Host-only: Dockerfile, docker build, docker run. The in-VM serial grader cannot verify Docker.",
    13: "Job with backoffLimit and activeDeadlineSeconds; restartPolicy Never.",
    14: "initContainer waits for Service DNS; shared emptyDir between init and main.",
    15: "helm repo add/update, helm install, helm get notes redirect to a file.",
    16: "startupProbe gates liveness/readiness until the container is ready.",
    17: "lifecycle.postStart and preStop exec hooks; adjust terminationGracePeriodSeconds.",
    18: "CRD in apiextensions.k8s.io/v1; then create namespaced Application CR.",
    19: "custom-columns and jsonpath; jq is optional for the script variant.",
    20: "Combine env, envFrom configMapKeyRef/secretKeyRef, and configMap volumeMount.",
}


def strip_read_tool_line_numbers(text: str) -> str:
    """Strip Cursor read_file prefixes like '     12|'."""
    lines = []
    for line in text.splitlines():
        m = re.match(r"^\s*\d+\|(.*)$", line)
        if m:
            lines.append(m.group(1))
        else:
            lines.append(line)
    return "\n".join(lines)


def legacy_to_document(legacy: list) -> dict:
    questions_out = []
    for item in legacy:
        n = item["id"]
        title = item["question"]
        blocks = []
        for c in item["content"]:
            b: dict = {"type": c["type"], "value": c["value"]}
            if c["type"] == "code":
                b["language"] = c.get("language") or "bash"
            blocks.append(b)
        stem_parts = [c["value"] for c in item["content"] if c["type"] == "text"]
        stem = stem_parts[0].strip() if stem_parts else title

        entry: dict = {
            "order": n,
            "id": fixed_uuid(n),
            "title": title,
            "domain": DOMAINS[n],
            "primaryNamespace": NS[n],
            "stem": stem,
            "hint": HINTS.get(n, "Refer to Kubernetes docs for the relevant API kind."),
            "verificationScript": VERIFY[n],
            "docsURL": None,
            "solutionBlocks": blocks,
        }
        if n in CHECK_CMD:
            tmo = 90 if n in (7, 18) else 60
            if n == 4:
                entry["checks"] = [
                    {
                        "kind": "scriptExit",
                        "command": "kubectl get configmap app-config -n configuration",
                        "expectExitCode": 0,
                        "timeoutSeconds": tmo,
                    },
                    {
                        "kind": "scriptExit",
                        "command": "kubectl get secret app-secret -n configuration",
                        "expectExitCode": 0,
                        "timeoutSeconds": tmo,
                    },
                ]
            else:
                entry["checks"] = [
                    {
                        "kind": "scriptExit",
                        "command": CHECK_CMD[n],
                        "expectExitCode": 0,
                        "timeoutSeconds": tmo,
                    }
                ]
        if n == 9:
            entry["stem"] = (
                "In namespace troubleshooting, a Deployment named broken-deployment exists but is not rolling out "
                "successfully (wrong image, resources, or policies). Diagnose with kubectl describe/logs and repair "
                "it until kubectl rollout status succeeds."
            )
        if n == 14:
            for b in entry.get("solutionBlocks", []):
                if b.get("type") == "code" and "app-with-init" in b.get("value", ""):
                    old = "  name: app-with-init\n  namespace: init-containers\nspec:"
                    new = "  name: app-with-init\n  namespace: init-containers\n  labels:\n    app: myservice\nspec:"
                    b["value"] = b["value"].replace(old, new, 1)
                    break
        if n == 1:
            entry["docsURL"] = "https://kubernetes.io/docs/concepts/workloads/pods/"
        if n == 10:
            entry["docsURL"] = "https://kubernetes.io/docs/concepts/services-networking/network-policies/"
        if n == 18:
            entry["docsURL"] = "https://kubernetes.io/docs/tasks/extend-kubernetes/custom-resources/custom-resource-definitions/"
        questions_out.append(entry)

    return {
        "schemaVersion": 1,
        "paper": {
            "id": "ckad-practice-exam-2",
            "title": "CKAD practice set 2",
            "summary": (
                "Twenty multi-topic tasks (namespaces, workloads, config, networking, state, Helm, CRDs). "
                "Converted from legacy array JSON to the app exam schema. Auto-checks use kubectl over the guest "
                "serial grader (Docker Basics has no checks). Q9 assumes a pre-existing broken Deployment in "
                "namespace troubleshooting—seed it before attempting fixes if your cluster is empty."
            ),
            "defaultTimeLimitSeconds": 7200,
        },
        "questions": questions_out,
    }


def main() -> None:
    if len(sys.argv) != 3:
        print("Usage: convert_ckad_practice_exam_2.py <legacy.json> <out.json>", file=sys.stderr)
        sys.exit(2)
    legacy_path = Path(sys.argv[1])
    out_path = Path(sys.argv[2])
    raw = legacy_path.read_text(encoding="utf-8")
    if raw.lstrip().startswith("["):
        legacy = json.loads(raw)
    else:
        legacy = json.loads(strip_read_tool_line_numbers(raw))
    doc = legacy_to_document(legacy)
    out_path.write_text(json.dumps(doc, indent=2) + "\n", encoding="utf-8")
    print(f"Wrote {len(doc['questions'])} questions to {out_path}")


if __name__ == "__main__":
    main()
