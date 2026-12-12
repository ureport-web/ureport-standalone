mongoose = require('mongoose')
ObjectId = mongoose.Types.ObjectId;
Schema = mongoose.Schema

systemSettingSchema = new Schema(
	name: {
		type: String
	},
	analysisSinceDay: {
		type: Number,
		default: 30
	},
	advance_analysis_settings: Schema.Types.Mixed,
	suggested_issue_types: Schema.Types.Mixed,
	notification: Schema.Types.Mixed,
	issue_tracking: Schema.Types.Mixed,
	tc_management: Schema.Types.Mixed,
	ai: Schema.Types.Mixed,
	license_key: { type: String },
	framework_presets: Schema.Types.Mixed,
	audit_retention_days: { type: Number, default: 90 },
	# Shape defined by the SSO plugin — see plugins/sso/index.js
	sso: Schema.Types.Mixed,
	# Shape defined by the auto-heal plugin — see plugins/auto-heal/index.js
	# { tokens: [{ hash, name, created_at, last_connected_at }], ...future settings }
	heal_agent: Schema.Types.Mixed,
	# Shape defined by the data-retention plugin: see plugins/data-retention/settings.js
	data_retention: Schema.Types.Mixed,
)

systemSettingSchema.statics.updateSetting = (setting, payload) ->
	if(payload)
		if(payload.analysisSinceDay)
			setting.analysisSinceDay = payload.analysisSinceDay
		if(payload.advance_analysis_settings)
			setting.advance_analysis_settings = payload.advance_analysis_settings
		if(payload.suggested_issue_types)
			setting.suggested_issue_types = payload.suggested_issue_types
		if(payload.notification)
			setting.notification = payload.notification
		if(payload.issue_tracking)
			setting.issue_tracking = payload.issue_tracking
		if(payload.tc_management)
			setting.tc_management = payload.tc_management
		if(payload.ai != undefined)
			setting.ai = payload.ai
		if(payload.license_key != undefined)
			setting.license_key = payload.license_key
		if(payload.framework_presets != undefined)
			setting.framework_presets = payload.framework_presets
			setting.markModified('framework_presets')
		if(payload.audit_retention_days != undefined)
			setting.audit_retention_days = payload.audit_retention_days
		if(payload.sso != undefined)
			setting.sso = payload.sso
			setting.markModified('sso')
module.exports = mongoose.model('SystemSetting', systemSettingSchema)
