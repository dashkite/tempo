import { test } from "@dashkite/amen"
import print from "@dashkite/amen-console"
import scheduler from "./scheduler"
import core from "./core"
import git from "./git"
import adversarial from "./adversarial"

do ->
  await print test "Tempo", [
    scheduler
    core
    git
    adversarial
  ]
