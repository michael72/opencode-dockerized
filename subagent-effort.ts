// OpenCode V2 plugin: run every subagent at one reasoning variant.
//
// Staged in the image and copied by entrypoint.sh to
// /etc/opencode/plugins/subagent-effort/index.ts when setting.subagent_effort
// is set; the value arrives as $SUBAGENT_EFFORT. OpenCode has no built-in
// setting for this: a subagent inherits the main session's model and variant.
import { Plugin } from "@opencode/plugin"

const variant = process.env.SUBAGENT_EFFORT

export default Plugin.define({
  id: "subagent-effort",
  async setup(ctx) {
    if (!variant) return

    await ctx.session.hook("experimental.model.resolve", async (event) => {
      if (event.model.variant === variant) return

      // Only subagent sessions have a parent; the main session is untouched.
      const session = await ctx.session.get({ sessionID: event.sessionID })
      if (!session.parentID) return

      // OpenCode fails on an unknown variant, so skip models that do not offer it.
      const { data: models } = await ctx.model.list()
      const model = models.find(
        (item) => item.id === event.model.id && item.providerID === event.model.providerID,
      )
      if (!model?.variants?.some((item) => item.id === variant)) return

      event.model = { ...event.model, variant }
    })
  },
})
