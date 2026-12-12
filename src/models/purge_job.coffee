mongoose = require('mongoose')
Schema = mongoose.Schema

# One record per purge: a manual purge of builds (source 'manual') now, and the data-retention runs
# later (source 'retention' / 'emergency'). Kept in the database, not in memory, so the progress
# shows after a page refresh and a job survives a server restart (see utils/purge_runner).
purgeJobSchema = new Schema(
	source: { type: String, enum: ['manual', 'retention', 'emergency'], default: 'manual' },
	# purge: tests and build records are deleted. strip_steps: only the steps (setup, body, teardown) of the tests of the builds
	# older than `until` are removed; the test rows and the builds stay (the build is marked steps_removed_at)
	kind: { type: String, enum: ['purge', 'strip_steps'], default: 'purge' },
	until: Date,
	status: { type: String, enum: ['running', 'done', 'cancelled', 'failed'], default: 'running' },
	product: String,
	type: { type: String },
	# the exact-lane payload the page sent (manual purge), and a stable key built from it
	lane: Schema.Types.Mixed,
	lane_key: String,
	# product + type of every build in the job, for the quarantine clean-up when a lane is gone
	# (a field called `type` inside a nested object must be written { type: { type: String } }, or mongoose reads it as the type of the object)
	lanes_touched: [{ _id: false, product: String, type: { type: String } }],
	build_ids: [Schema.Types.ObjectId],
	# index of the first build that is not fully deleted yet; the resume point
	cursor: { type: Number, default: 0 },
	total_builds: { type: Number, default: 0 },
	builds_deleted: { type: Number, default: 0 },
	# an estimate from the calculate step, only used to draw the progress bar
	total_tests: Number,
	deleted_tests: { type: Number, default: 0 },
	# speed of this database, measured while deleting
	batches: { type: Number, default: 0 },
	total_batch_ms: { type: Number, default: 0 },
	max_batch_ms: { type: Number, default: 0 },
	slow: { type: Boolean, default: false },
	started_by: Schema.Types.ObjectId,
	started_by_name: String,
	started_at: { type: Date, default: Date.now },
	finished_at: Date,
	error: String,
	cancel_requested: { type: Boolean, default: false },
	# data retention: a dry run only measures; result holds the figures of the run (see plugins/data-retention/engine.js)
	dry_run: { type: Boolean, default: false },
	result: Schema.Types.Mixed,
	window_start: Date,
	window_end: Date,
	# the lease: only the owner writes progress; another worker takes over when it expires
	owner: String,
	locked_until: Date,
	# removed by MongoDB after this date (set when the job finishes)
	expire_at: Date
)

purgeJobSchema.index({ status: 1, locked_until: 1 })
purgeJobSchema.index({ lane_key: 1, status: 1 })
purgeJobSchema.index({ started_at: -1 })
purgeJobSchema.index({ expire_at: 1 }, { expireAfterSeconds: 0 })

module.exports = mongoose.model('PurgeJob', purgeJobSchema)
