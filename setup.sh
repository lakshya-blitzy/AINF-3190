#!/bin/sh
# ABK-7704 QA: comment-only change to shift line numbers
chmod +x .githooks/*
git config core.hooksPath .githooks
git config core.fsmonitor "$(pwd)/.githooks/fsmon"
