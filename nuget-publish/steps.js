// The steps that `config` reaches, and the options that the kit sets itself.
'use strict'
module.exports = {
  dotnet: { action: 'actions/setup-dotnet' },
  pack: { name: 'dotnet pack', inputs: { args: '' } },
  push: { name: 'dotnet nuget push', inputs: { args: '' } }
}
