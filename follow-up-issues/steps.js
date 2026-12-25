// The steps that `config` reaches, and the options that the kit sets itself.
'use strict'
const installs = 'the kit installs it'
module.exports = {
  claude: {
    action: 'anthropics/claude-code-action',
    kit: {
      claude_code_oauth_token: 'use the input claude-code-oauth-token',
      github_token: 'the kit counts only what the Claude app posts',
      prompt: 'the kit checks what this prompt asks for. Use the input instructions',
      additional_permissions: 'the kit files issues with read-only contents',
      settings: 'the kit denies edits here. Use --disallowedTools in claude_args to deny more',
      track_progress: 'the kit has Claude post its own comment',
      use_sticky_comment: 'the kit has Claude post its own comment',
      path_to_claude_code_executable: installs,
      path_to_bun_executable: installs
    },
    // A bot can put the label on too.
    defaults: { allowed_bots: '*' }
  }
}
