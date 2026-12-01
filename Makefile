SHELL := /usr/bin/env bash
ENVIRONMENT ?= dev

.PHONY: help bootstrap plan apply destroy render validate test smoke port-forward-argocd port-forward-grafana

help:
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "%-22s %s\n", $$1, $$2}'

bootstrap: ## Provision EKS + Argo CD and register the app-of-apps
	ENVIRONMENT=$(ENVIRONMENT) ./scripts/bootstrap.sh

plan: ## Show the Terraform plan
	terraform -chdir=terraform init -backend-config=envs/$(ENVIRONMENT)/backend.hcl
	terraform -chdir=terraform plan -var-file=envs/$(ENVIRONMENT)/terraform.tfvars

apply: ## Apply the Terraform stack
	terraform -chdir=terraform apply -var-file=envs/$(ENVIRONMENT)/terraform.tfvars

destroy: ## Destroy the Terraform stack (not the state bucket)
	terraform -chdir=terraform destroy -var-file=envs/$(ENVIRONMENT)/terraform.tfvars

render: ## Re-render IRSA values from Terraform outputs
	./scripts/render-gitops.sh

validate: ## Run all locally available linters and tests
	./scripts/validate.sh

test: ## Run the application unit tests
	PYTHONPATH=app python3 -m pytest -q app/tests

smoke: ## Verify the workload, metrics and service from inside the cluster
	./scripts/smoke-test.sh

port-forward-argocd: ## Open Argo CD at https://localhost:8081
	kubectl -n argocd port-forward svc/argocd-server 8081:443

port-forward-grafana: ## Open Grafana at http://localhost:3000
	kubectl -n monitoring port-forward svc/kube-prometheus-stack-grafana 3000:80
