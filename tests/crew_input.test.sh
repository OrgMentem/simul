#!/bin/bash
# Input to a crew card: tests/helpers/crew_input_cases.luau.
exec bash "$(dirname "$0")/helpers/roster_harness.sh" crew_input_cases
