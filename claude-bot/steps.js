// The steps that `config` reaches, and the options that the kit sets itself.
'use strict'
const installs = 'the kit installs it'
const app = 'use the inputs app-id and app-private-key'
module.exports = {
  claude: {
    action: 'anthropics/claude-code-action',
    kit: {
      claude_code_oauth_token: 'use the input claude-code-oauth-token',
      github_token: app,
      prompt: 'the comment is the prompt. Use the input instructions',
      path_to_claude_code_executable: installs,
      path_to_bun_executable: installs
    },
    // So that Claude can read why a check failed.
    defaults: { additional_permissions: 'actions: read' }
  },
  app: { action: 'actions/create-github-app-token', kit: { 'client-id': app, 'app-id': app, 'private-key': app } }
}
