// The steps that `config` reaches, and the options that the kit sets itself.
'use strict'
const action = 'anthropics/claude-code-action'
const kit = {
  prompt: 'the merge gate reads the format that the kit asks for. Use the inputs about and focus',
  claude_code_oauth_token: 'use the input claude-code-oauth-token',
  github_token: 'the gate counts only what the Claude app posts',
  additional_permissions: 'the review runs with read-only contents',
  settings: 'the kit denies edits here. Use --disallowedTools in claude_args to deny more',
  track_progress: 'the kit has the review post its own comment',
  use_sticky_comment: 'the kit has the review post its own comment',
  path_to_claude_code_executable: 'the kit installs it',
  path_to_bun_executable: 'the kit installs it'
}
module.exports = { review: { action, kit }, classify: { action, kit } }
