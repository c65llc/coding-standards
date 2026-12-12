.PHONY: help ls setup sync-standards diff-standards check-standards update-standards setup-agents add-copilot-instructions doctor worktree-gc merge-standards lint-standards generate-standards-lists check-agent-configs website-dev website-build website-preview test-website test test-scripts test-bootstrap test-gh-task test-setup-safe test-lint-standards test-generate-standards-lists test-profiles test-worktree-gc test-website-csp test-containerized-dev test-github-gates

help: ## Show this help message
	@echo "Standards Repository Management"
	@echo ""
	@echo "Available targets:"
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-20s\033[0m %s\n", $$1, $$2}'

ls: ## List all available make targets
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | sed 's/:.*//' | sort

setup: ## Run setup script to configure standards in a project
	@./scripts/setup.sh

sync-standards: ## Sync standards files and update .cursorrules
	@./scripts/sync-standards.sh

diff-standards: ## Show what sync-standards would change
	@./scripts/diff-standards.sh

check-standards: ## Check if standards are up to date
	@if [ -d ".standards" ]; then \
		cd .standards && \
		git fetch origin >/dev/null 2>&1 && \
		LOCAL=$$(git rev-parse HEAD) && \
		REMOTE=$$(git rev-parse origin/main 2>/dev/null || git rev-parse origin/master 2>/dev/null) && \
		if [ "$$LOCAL" != "$$REMOTE" ] && [ -n "$$REMOTE" ]; then \
			echo "⚠️  Standards are out of date. Run 'make sync-standards'"; \
			exit 1; \
		else \
			echo "✅ Standards are up to date"; \
		fi; \
	else \
		echo "ℹ️  Not a project with standards submodule"; \
	fi

update-standards: ## Update standards submodule to latest and re-sync agent configs
	@if [ -d ".standards" ]; then \
		./.standards/scripts/sync-standards.sh && \
		echo "✅ Standards updated"; \
	else \
		echo "❌ No .standards directory found"; \
		exit 1; \
	fi

lint: ## Lint all markdown files
	@command -v markdownlint >/dev/null 2>&1 && \
		markdownlint *.md || \
		echo "ℹ️  markdownlint not installed, skipping"

format: ## Format all markdown files (if formatter available)
	@command -v prettier >/dev/null 2>&1 && \
		prettier --write "*.md" || \
		echo "ℹ️  prettier not installed, skipping"

test-scripts: ## Test setup and sync scripts
	@python3 -m unittest discover -s .github/actions/review-gate -p 'test_*.py'
	@echo "Syntax-checking all shell scripts (bash -n)..."
	@fail=0; \
	for f in $$(find scripts website/scripts -name '*.sh' 2>/dev/null) bin/gh-task install.sh; do \
		[ -f "$$f" ] || continue; \
		if bash -n "$$f"; then \
			echo "  ✅ $$f"; \
		else \
			echo "  ❌ $$f"; fail=1; \
		fi; \
	done; \
	if [ "$$fail" -ne 0 ]; then echo "❌ Syntax errors found"; exit 1; fi; \
	echo "✅ All shell scripts syntax valid"
	@echo "Testing format-results.py..."
	@./scripts/test-format-results.sh

test-bootstrap: ## Run functional tests on bootstrap scripts
	@./scripts/test-bootstrap.sh

test-gh-task: ## Run comprehensive tests on gh-task CLI
	@./scripts/test-gh-task.sh

test-setup-safe: ## Run functional tests on safe-setup behavior (1.2)
	@./scripts/test-setup-safe.sh

test-lint-standards: ## Run functional tests on lint-standards.sh and lint-checks modules
	@./scripts/test-lint-standards.sh

test-generate-standards-lists: ## Run functional tests on generate-standards-lists.sh (agent config generator)
	@./scripts/test-generate-standards-lists.sh

test-profiles: ## Run functional tests on the profiles selector (lib, assemblers, sync, detect-profiles, doctor)
	@./scripts/test-profiles.sh

test-worktree-gc: ## Run functional tests on worktree-gc.sh, the doctor Worktrees check and the pre-commit worktree guard
	@./scripts/test-worktree-gc.sh

test-website-csp: ## Run functional tests on the website CSP post-build step (needs node)
	@./website/scripts/test-csp-postbuild.sh

test-containerized-dev: ## Run functional tests on the containerized-dev kit egress layer (setup-proxy.sh, egress sidecar entrypoint, compose contract)
	@./scripts/test-containerized-dev.sh

test: test-github-gates test-scripts test-bootstrap test-gh-task test-setup-safe test-lint-standards test-generate-standards-lists test-profiles test-worktree-gc test-website-csp test-containerized-dev ## Run all tests

setup-agents: ## Setup AI agent configurations (Copilot, Aider, Codex)
	@if [ -d ".standards" ]; then \
		./.standards/scripts/setup.sh; \
	elif [ -f "scripts/setup.sh" ]; then \
		./scripts/setup.sh; \
	else \
		echo "❌ Standards directory not found. Run install script first."; \
		exit 1; \
	fi

add-copilot-instructions: ## Create PR to add GitHub Copilot custom instructions for code review
	@if [ -d ".standards" ] && [ -f ".standards/scripts/add-copilot-instructions-pr.sh" ]; then \
		./.standards/scripts/add-copilot-instructions-pr.sh; \
	elif [ -f "scripts/add-copilot-instructions-pr.sh" ]; then \
		./scripts/add-copilot-instructions-pr.sh; \
	else \
		echo "❌ add-copilot-instructions-pr.sh script not found"; \
		exit 1; \
	fi

doctor: ## Run standards health check
	@./scripts/doctor.sh

worktree-gc: ## Remove merged, gone and stale agent worktrees; report the rest (ARGS="--dry-run" to preview)
	@./scripts/worktree-gc.sh $(ARGS)

merge-standards: ## Print the pending merge plan for manual / CLI review
	@if [ -f .standards-pending/MERGE_PLAN.md ]; then \
		cat .standards-pending/MERGE_PLAN.md; \
	else \
		echo "No pending standards updates. (.standards-pending/MERGE_PLAN.md not found)"; \
	fi

lint-standards: ## Run standards compliance linter
	@./scripts/lint-standards.sh

generate-standards-lists: ## Regenerate the standards lists inside agent configs from the standards/ tree
	@./scripts/generate-standards-lists.sh

check-agent-configs: ## Fail if any agent config is stale, cites a missing standard, or omits an existing one
	@./scripts/generate-standards-lists.sh --check

website-dev: ## Start the website dev server
	@cd website && npm run dev

website-build: ## Build the website for production
	@cd website && npm run build

test-website: ## Build the website and run its tests (needs node and website/node_modules)
	@cd website && npm run build && npm test

website-preview: ## Preview the production build locally
	@cd website && npm run preview


test-github-gates: ## Test GitHub merge-gate audit and explicit rollout behavior
	@./scripts/test-github-gates.sh
