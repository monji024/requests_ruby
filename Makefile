GEMSPEC := requests_ruby.gemspec
GEM     := $(shell ruby -e "puts Gem::Specification.load('$(GEMSPEC)').file_name" 2>/dev/null)

.PHONY: help test console build install release clean lint

help:
	@echo "requests_ruby - available targets:"
	@echo "  make test      run the test suite (spec/requests_spec.rb)"
	@echo "  make console   drop into an irb session with the lib pre-loaded"
	@echo "  make build     build the .gem file into pkg/"
	@echo "  make install   build + install the gem locally"
	@echo "  make release   build + push to rubygems.org (needs credentials)"
	@echo "  make lint      run rubocop if you have it installed"
	@echo "  make clean     remove build artifacts"

test:
	ruby spec/requests_spec.rb

console:
	ruby -Ilib -r requests -r irb -e "IRB.start"

build:
	mkdir -p pkg
	gem build $(GEMSPEC) --output pkg/$(GEM)

install: build
	gem install pkg/$(GEM)

release: build
	gem push pkg/$(GEM)

lint:
	@which rubocop > /dev/null 2>&1 && rubocop lib || echo "rubocop not installed, skipping (gem install rubocop)"

clean:
	rm -rf pkg
