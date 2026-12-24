#!/bin/bash
# Keys and copies that must not go to another target: typing after a field
# closes by itself, a question that replaced another one, a cut token.
exec bash "$(dirname "$0")/helpers/roster_harness.sh" input_keys_cases
