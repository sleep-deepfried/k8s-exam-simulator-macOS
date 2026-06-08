//
//  CKADQuestionBank.swift
//  k8s-exam-simulator
//

import Foundation

enum CKADQuestionBank {

    /// Questions for a chosen exam paper (before shuffling). JSON papers load from ``Resources/Exams/``; missing JSON falls back to Set A.
    static func questions(for paper: CKADExamPaper) -> [CKADQuestion] {
        switch paper {
        case .practiceSetA: return setA
        case .practiceSetB:
            if let json = CKADExamJSONLoader.loadPracticeExam() {
                return json
            }
            return setA
        case .practiceSet2:
            if let json = CKADExamJSONLoader.loadExamQuestions(for: .practiceSet2) {
                return json
            }
            return setA
        }
    }

    static func questionCount(for paper: CKADExamPaper) -> Int {
        questions(for: paper).count
    }

    /// Total exam seconds for the paper (JSON papers read `paper.defaultTimeLimitSeconds` from their bundle file).
    static func examDurationSeconds(for paper: CKADExamPaper) -> Int {
        CKADExamJSONLoader.examDurationSeconds(for: paper)
    }

    // MARK: - Question sets

    /// Primary practice bank (rename / split freely as you add your 21-question sets).
    private static let setA: [CKADQuestion] = [

        // MARK: Application Design & Build (20%) — 3 questions

        CKADQuestion(
            id: UUID(),
            domain: .applicationDesignAndBuild,
            title: "Sidecar Pod",
            namespace: "ckad",
            task: """
            Create a Pod named `logger` in namespace `ckad` with two containers:

            • Main container: name `web`, image `nginx:alpine`
            • Sidecar container: name `log-tail`, image `busybox:latest`, command `["sh", "-c", "tail -f /var/log/nginx/access.log"]`

            Both containers must share a volume named `logs` mounted at `/var/log/nginx`.
            Use an `emptyDir` volume.

            The Pod should be running before you mark this complete.
            """,
            hint: """
            Write a Pod manifest with two entries under `spec.containers`. \
            Define a single `emptyDir` volume under `spec.volumes` and add a `volumeMounts` \
            entry to each container pointing at `/var/log/nginx`.
            """,
            verificationScript: """
            # Check pod is running
            kubectl get pod logger -n ckad

            # Verify both containers are listed
            kubectl get pod logger -n ckad -o jsonpath='{.spec.containers[*].name}'

            # Verify shared volume
            kubectl get pod logger -n ckad -o jsonpath='{.spec.volumes[*].name}'
            """,
            docsURL: "https://kubernetes.io/docs/concepts/workloads/pods/#how-pods-manage-multiple-containers",
            gradingChecks: [
                CKADGradingCheck(
                    command: "kubectl get pod logger -n ckad",
                    expectExitCode: 0,
                    timeoutSeconds: 60
                ),
            ]
        ),

        CKADQuestion(
            id: UUID(),
            domain: .applicationDesignAndBuild,
            title: "CronJob",
            namespace: "ckad",
            task: """
            Create a CronJob named `cleanup` in namespace `ckad` that:

            • Runs the command `echo "cleanup done"` using image `busybox:latest`
            • Executes every 5 minutes
            • Keeps 3 successful job records (`successfulJobsHistoryLimit: 3`)
            • Keeps 1 failed job record (`failedJobsHistoryLimit: 1`)
            """,
            hint: "The cron expression for every 5 minutes is `*/5 * * * *`.",
            verificationScript: """
            kubectl get cronjob cleanup -n ckad

            # Verify schedule
            kubectl get cronjob cleanup -n ckad -o jsonpath='{.spec.schedule}'

            # Verify history limits
            kubectl get cronjob cleanup -n ckad -o jsonpath='{.spec.successfulJobsHistoryLimit}'
            """,
            docsURL: "https://kubernetes.io/docs/concepts/workloads/controllers/cron-jobs/"
        ),

        CKADQuestion(
            id: UUID(),
            domain: .applicationDesignAndBuild,
            title: "Parallel Job",
            namespace: "ckad",
            task: """
            Create a Job named `data-processor` in namespace `ckad` that:

            • Runs `echo "processed"` using image `busybox:latest`
            • Has `parallelism: 3` (three Pods run simultaneously)
            • Has `completions: 6` (six successful completions required)

            Wait for the job to finish, then verify the completion count.
            """,
            hint: "`kubectl create job` does not support `--parallelism`. Write a YAML manifest with `spec.parallelism` and `spec.completions` set directly.",
            verificationScript: """
            kubectl get job data-processor -n ckad

            # Verify parallelism
            kubectl get job data-processor -n ckad -o jsonpath='{.spec.parallelism}'

            # Verify completions
            kubectl get job data-processor -n ckad -o jsonpath='{.spec.completions}'
            """,
            docsURL: "https://kubernetes.io/docs/concepts/workloads/controllers/job/#parallel-jobs"
        ),

        // MARK: Application Deployment (20%) — 3 questions

        CKADQuestion(
            id: UUID(),
            domain: .applicationDeployment,
            title: "Rolling Update",
            namespace: "ckad",
            task: """
            Create a Deployment named `webapp` in namespace `ckad` with:

            • 3 replicas of `nginx:1.24`
            • Rolling update strategy: `maxUnavailable: 1`, `maxSurge: 1`

            Then update the Deployment image to `nginx:1.25` and verify the rollout completes successfully.
            """,
            hint: "Use `kubectl set image deployment/webapp nginx=nginx:1.25 -n ckad` after creating the initial deployment. Track progress with `kubectl rollout status`.",
            verificationScript: """
            # Verify rollout completed
            kubectl rollout status deployment/webapp -n ckad

            # Verify image is updated
            kubectl get deployment webapp -n ckad -o jsonpath='{.spec.template.spec.containers[0].image}'

            # Verify update strategy
            kubectl get deployment webapp -n ckad -o jsonpath='{.spec.strategy.rollingUpdate}'
            """,
            docsURL: "https://kubernetes.io/docs/concepts/workloads/controllers/deployment/#rolling-update-deployment"
        ),

        CKADQuestion(
            id: UUID(),
            domain: .applicationDeployment,
            title: "Rollback",
            namespace: "ckad",
            task: """
            Set up and resolve a bad rollout:

            1. Create a Deployment named `api` in namespace `ckad`:
               kubectl create deployment api --image=nginx:1.24 -n ckad

            2. Update it to a broken image:
               kubectl set image deployment/api nginx=nginx:broken -n ckad

            3. Roll the Deployment back to the previous (working) revision.

            Verify that the Pods are running and the image has reverted.
            """,
            hint: "Use `kubectl rollout undo deployment/api -n ckad`. Check history first with `kubectl rollout history deployment/api -n ckad`.",
            verificationScript: """
            # Check rollout history
            kubectl rollout history deployment/api -n ckad

            # Verify pods are running
            kubectl get pods -n ckad -l app=api

            # Verify image reverted
            kubectl get deployment api -n ckad -o jsonpath='{.spec.template.spec.containers[0].image}'
            """,
            docsURL: "https://kubernetes.io/docs/concepts/workloads/controllers/deployment/#rolling-back-a-deployment"
        ),

        CKADQuestion(
            id: UUID(),
            domain: .applicationDeployment,
            title: "HPA",
            namespace: "ckad",
            task: """
            Create a Deployment named `frontend` with 2 replicas of `nginx:alpine` in namespace `ckad`:
              kubectl create deployment frontend --image=nginx:alpine --replicas=2 -n ckad

            Then create a HorizontalPodAutoscaler named `frontend-hpa` that:

            • Targets the `frontend` Deployment
            • Minimum replicas: 2
            • Maximum replicas: 10
            • CPU utilisation target: 60 %

            Note: HPA requires metrics-server to function fully; for this exercise verifying the object is sufficient.
            """,
            hint: "`kubectl autoscale deployment frontend --name=frontend-hpa --min=2 --max=10 --cpu-percent=60 -n ckad`",
            verificationScript: """
            kubectl get hpa frontend-hpa -n ckad

            kubectl get hpa frontend-hpa -n ckad -o jsonpath='{.spec.minReplicas}'
            kubectl get hpa frontend-hpa -n ckad -o jsonpath='{.spec.maxReplicas}'
            kubectl get hpa frontend-hpa -n ckad -o jsonpath='{.spec.metrics[0].resource.target.averageUtilization}'
            """,
            docsURL: "https://kubernetes.io/docs/tasks/run-application/horizontal-pod-autoscale-walkthrough/"
        ),

        // MARK: Observability & Maintenance (15%) — 2 questions

        CKADQuestion(
            id: UUID(),
            domain: .observabilityAndMaintenance,
            title: "Liveness & Readiness Probes",
            namespace: "ckad",
            task: """
            Create a Deployment named `api-server` in namespace `ckad` with 1 replica of `nginx:alpine`.

            Add the following probes to the container:

            Liveness probe:
            • HTTP GET `/healthz` on port 80
            • `initialDelaySeconds: 10`
            • `periodSeconds: 5`

            Readiness probe:
            • HTTP GET `/ready` on port 80
            • `initialDelaySeconds: 5`
            • `periodSeconds: 3`
            """,
            hint: "Probes are defined under `spec.template.spec.containers[].livenessProbe` and `.readinessProbe`. Use `httpGet.path` and `httpGet.port`.",
            verificationScript: """
            kubectl get deployment api-server -n ckad

            # Verify liveness probe
            kubectl get deployment api-server -n ckad \\
              -o jsonpath='{.spec.template.spec.containers[0].livenessProbe}'

            # Verify readiness probe
            kubectl get deployment api-server -n ckad \\
              -o jsonpath='{.spec.template.spec.containers[0].readinessProbe}'
            """,
            docsURL: "https://kubernetes.io/docs/tasks/configure-pod-container/configure-liveness-readiness-startup-probes/"
        ),

        CKADQuestion(
            id: UUID(),
            domain: .observabilityAndMaintenance,
            title: "Debug CrashLoopBackOff",
            namespace: "ckad",
            task: """
            Create a broken Pod, then fix it.

            Step 1 — create the broken pod:
              kubectl run broken-pod --image=busybox:latest -n ckad \\
                --command -- sh -c "sleep abc"

            Step 2 — observe the CrashLoopBackOff state:
              kubectl get pod broken-pod -n ckad
              kubectl logs broken-pod -n ckad
              kubectl describe pod broken-pod -n ckad

            Step 3 — delete the broken pod and recreate it with a valid sleep command so it stays Running:
              kubectl delete pod broken-pod -n ckad
              # recreate with sleep 3600
            """,
            hint: "`sleep abc` is not a valid argument — busybox's sleep requires an integer. Recreate with `--command -- sleep 3600` to keep the pod alive.",
            verificationScript: """
            # Pod should be Running, not CrashLoopBackOff
            kubectl get pod broken-pod -n ckad

            # Should show no error in logs
            kubectl logs broken-pod -n ckad
            """,
            docsURL: "https://kubernetes.io/docs/tasks/debug/debug-application/debug-pods/"
        ),

        // MARK: Config, Env & Security (25%) — 4 questions

        CKADQuestion(
            id: UUID(),
            domain: .configEnvSecurity,
            title: "ConfigMap Env Vars",
            namespace: "ckad",
            task: """
            Create a ConfigMap named `app-config` in namespace `ckad` with the following data:
            • `APP_COLOR=blue`
            • `APP_MODE=production`

            Create a Pod named `configured-pod` running `nginx:alpine` in the same namespace. \
            Inject all keys from `app-config` as environment variables using `envFrom`.

            Verify the variables appear inside the container.
            """,
            hint: "Use `kubectl create configmap app-config --from-literal=APP_COLOR=blue --from-literal=APP_MODE=production -n ckad`. In the Pod spec use `envFrom.configMapRef.name: app-config`.",
            verificationScript: """
            kubectl get configmap app-config -n ckad

            # Verify env vars are injected
            kubectl exec configured-pod -n ckad -- env | grep APP
            """,
            docsURL: "https://kubernetes.io/docs/tasks/configure-pod-container/configure-pod-configmap/#configure-all-key-value-pairs-in-a-configmap-as-container-environment-variables"
        ),

        CKADQuestion(
            id: UUID(),
            domain: .configEnvSecurity,
            title: "Secret as Volume",
            namespace: "ckad",
            task: """
            Create a Secret named `db-creds` in namespace `ckad` containing:
            • `username=admin`
            • `password=s3cr3t`

            Create a Pod named `db-app` running `nginx:alpine` in the same namespace. \
            Mount the secret as a volume at `/etc/db-creds` inside the container.

            Verify that both files (`username` and `password`) appear at the mount path.
            """,
            hint: "Use `kubectl create secret generic db-creds --from-literal=username=admin --from-literal=password=s3cr3t -n ckad`. In the Pod spec define a `volumes` entry with `secret.secretName: db-creds` and a `volumeMounts` entry at `/etc/db-creds`.",
            verificationScript: """
            kubectl get secret db-creds -n ckad

            # Verify files are mounted
            kubectl exec db-app -n ckad -- ls /etc/db-creds

            # Read the username value
            kubectl exec db-app -n ckad -- cat /etc/db-creds/username
            """,
            docsURL: "https://kubernetes.io/docs/concepts/configuration/secret/#using-secrets-as-files-from-a-pod"
        ),

        CKADQuestion(
            id: UUID(),
            domain: .configEnvSecurity,
            title: "Resource Requests & Limits",
            namespace: "ckad",
            task: """
            Create a Pod named `resource-pod` in namespace `ckad` running `nginx:alpine` with:

            Requests:
            • `cpu: 100m`
            • `memory: 128Mi`

            Limits:
            • `cpu: 500m`
            • `memory: 256Mi`
            """,
            hint: "Resources are defined under `spec.containers[].resources`. Use separate `requests` and `limits` blocks.",
            verificationScript: """
            kubectl get pod resource-pod -n ckad

            # Verify resources
            kubectl get pod resource-pod -n ckad \\
              -o jsonpath='{.spec.containers[0].resources}'
            """,
            docsURL: "https://kubernetes.io/docs/concepts/configuration/manage-resources-containers/"
        ),

        CKADQuestion(
            id: UUID(),
            domain: .configEnvSecurity,
            title: "ServiceAccount + RBAC",
            namespace: "ckad",
            task: """
            In namespace `ckad`, complete all three steps:

            1. Create a ServiceAccount named `deploy-viewer`.

            2. Create a Role named `deployment-reader` that allows `get`, `list`, and `watch` \
               on `deployments` in the `apps` API group.

            3. Create a RoleBinding named `deploy-viewer-binding` that binds \
               `deployment-reader` to `deploy-viewer`.

            Verify the ServiceAccount can list deployments.
            """,
            hint: """
            kubectl create serviceaccount deploy-viewer -n ckad
            kubectl create role deployment-reader \\
              --resource=deployments --verbs=get,list,watch -n ckad
            kubectl create rolebinding deploy-viewer-binding \\
              --role=deployment-reader --serviceaccount=ckad:deploy-viewer -n ckad
            """,
            verificationScript: """
            kubectl get serviceaccount deploy-viewer -n ckad
            kubectl get role deployment-reader -n ckad
            kubectl get rolebinding deploy-viewer-binding -n ckad

            # Verify access
            kubectl auth can-i list deployments -n ckad \\
              --as=system:serviceaccount:ckad:deploy-viewer
            """,
            docsURL: "https://kubernetes.io/docs/reference/access-authn-authz/rbac/#rolebinding-and-clusterrolebinding"
        ),

        // MARK: Services & Networking (20%) — 3 questions

        CKADQuestion(
            id: UUID(),
            domain: .servicesAndNetworking,
            title: "ClusterIP & NodePort",
            namespace: "ckad",
            task: """
            Ensure a Deployment named `webapp` with `nginx:alpine` exists in namespace `ckad` \
            (create it if you haven't already: `kubectl create deployment webapp --image=nginx:alpine --replicas=2 -n ckad`).

            1. Create a ClusterIP Service named `webapp-clusterip` on port 80, \
               targeting container port 80.

            2. Create a NodePort Service named `webapp-nodeport` on port 80, \
               with `nodePort: 30080`.
            """,
            hint: """
            kubectl expose deployment webapp --name=webapp-clusterip --port=80 --type=ClusterIP -n ckad

            For NodePort with a fixed nodePort, write a YAML manifest or use:
            kubectl expose deployment webapp --name=webapp-nodeport --port=80 --type=NodePort -n ckad
            # then patch: kubectl patch svc webapp-nodeport -n ckad -p '{"spec":{"ports":[{"port":80,"nodePort":30080}]}}'
            """,
            verificationScript: """
            kubectl get svc webapp-clusterip -n ckad
            kubectl get svc webapp-nodeport -n ckad

            # Verify nodePort
            kubectl get svc webapp-nodeport -n ckad \\
              -o jsonpath='{.spec.ports[0].nodePort}'
            """,
            docsURL: "https://kubernetes.io/docs/concepts/services-networking/service/"
        ),

        CKADQuestion(
            id: UUID(),
            domain: .servicesAndNetworking,
            title: "NetworkPolicy",
            namespace: "ckad",
            task: """
            Create a NetworkPolicy named `allow-frontend` in namespace `ckad` that:

            • Applies to Pods with label `app=backend`
            • Allows ingress traffic only from Pods with label `app=frontend`
            • Restricts that ingress to port 8080 only
            • Denies all other ingress to selected Pods

            Confirm the policy exists and inspect its spec.
            """,
            hint: "The NetworkPolicy spec needs a `podSelector` (targets `app=backend`), `policyTypes: [Ingress]`, and an `ingress` rule with a `from` entry using `podSelector` matching `app=frontend` and a `ports` entry for port 8080.",
            verificationScript: """
            kubectl get networkpolicy allow-frontend -n ckad

            # Inspect full spec
            kubectl get networkpolicy allow-frontend -n ckad -o yaml
            """,
            docsURL: "https://kubernetes.io/docs/concepts/services-networking/network-policies/"
        ),

        CKADQuestion(
            id: UUID(),
            domain: .servicesAndNetworking,
            title: "Ingress",
            namespace: "ckad",
            task: """
            Ensure the Service `webapp-clusterip` exists in namespace `ckad` (from the ClusterIP & NodePort question).

            Create an Ingress resource named `webapp-ingress` in namespace `ckad` that:

            • Uses Ingress class `nginx`
            • Routes HTTP traffic for host `exam.local` at path `/` to Service `webapp-clusterip` on port 80
            • Uses path type `Prefix`
            """,
            hint: "`kubectl create ingress webapp-ingress --class=nginx --rule=\"exam.local/=webapp-clusterip:80\" -n ckad`",
            verificationScript: """
            kubectl get ingress webapp-ingress -n ckad

            # Verify host
            kubectl get ingress webapp-ingress -n ckad \\
              -o jsonpath='{.spec.rules[0].host}'

            # Inspect full spec
            kubectl get ingress webapp-ingress -n ckad -o yaml
            """,
            docsURL: "https://kubernetes.io/docs/concepts/services-networking/ingress/"
        ),
    ]
}
