# Lab Scenarios

Put Kubernetes manifests (YAML), shell scripts, and scenario notes here. In the app, point **Lab Scenarios** at this folder (or any directory you use for exams).

Inside the Linux VM, mount the virtiofs share (tag `labscenarios` — see **Guest setup** in the app) and use paths such as `/mnt/lab/` to access the same files.

Suggested layout:

- `scenarios/` — manifests to `kubectl apply -f`
- `scripts/` — helper shell scripts