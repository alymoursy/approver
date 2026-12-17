.PHONY: help dev test doctor install

help:
	@echo 'make dev      Build from source in build/ and run the tests'
	@echo 'make test     Run the tests without building the app'
	@echo 'make doctor   Check local prerequisites without changing anything'
	@echo 'make install  Set up Cua Driver, Claude and Approver.app for daily use'

dev: test
	@sh build.sh --local
	@plutil -lint build/Approver.app/Contents/Info.plist
	@codesign --verify --strict build/Approver.app
	@echo 'Ready. Run open build/Approver.app to see the app in Off mode.'

test:
	@for file in build.sh package.sh run.sh scripts/*.sh; do sh -n "$$file" || exit 1; done
	@bash -n setup.sh
	@sh scripts/bootstrap.sh
	@.venv/bin/python -m unittest discover -s tests -v

doctor:
	@sh scripts/doctor.sh

install:
	@bash setup.sh
