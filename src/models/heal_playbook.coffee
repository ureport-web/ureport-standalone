mongoose = require('mongoose')
Schema = mongoose.Schema

healPlaybookSchema = new Schema(
  name: { type: String, required: true }
  active: { type: Boolean, default: true }
  # pipeline config
  # {
  #   checkout:  { enabled, branchPrefix, baseBranch }
  #   aiFix:     { enabled, instructions }
  #   createPr:  { enabled, titleTemplate, baseBranch }
  # }
  pipeline: Schema.Types.Mixed
  # Names of the environment variables the agent must have for this playbook (never their values)
  required_env: { type: [String], default: [] }
  created_at: { type: Date, default: Date.now }
  updated_at: { type: Date, default: Date.now }
)

module.exports = mongoose.model('HealPlaybook', healPlaybookSchema)
