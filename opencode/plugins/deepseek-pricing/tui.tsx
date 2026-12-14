import { Plugin } from "@opencode/plugin/tui"
import { createSignal } from "solid-js"
import { getDeepSeekPricing } from "./schedule.mjs"

const REFRESH_INTERVAL_MS = 15_000

export default Plugin.define({
  id: "deepseek.pricing.tui",
  setup(context) {
    const [now, setNow] = createSignal(Date.now())
    const interval = setInterval(() => setNow(Date.now()), REFRESH_INTERVAL_MS)

    function PricingStatus() {
      const pricing = () => getDeepSeekPricing(now())
      const statusColor = () =>
        pricing().period === "off-peak"
          ? context.theme.text.feedback.success.base
          : context.theme.text.feedback.warning.base

      return (
        <box flexDirection="row" flexShrink={0} gap={1}>
          <text fg={statusColor()}>●</text>
          <text fg={context.theme.text.muted}>DeepSeek</text>
          <text fg={statusColor()}>{pricing().label}</text>
        </box>
      )
    }

    const unregisterHome = context.ui.slot({
      append: "home.footer.status",
      render: () => <PricingStatus />,
    })
    const unregisterPrompt = context.ui.slot({
      append: "prompt.footer.status",
      render: () => <PricingStatus />,
    })

    return () => {
      clearInterval(interval)
      unregisterHome()
      unregisterPrompt()
    }
  },
})
