require("coffee-script/register");

config = require("config");

const path = require("path");
const express = require("express");
const cookieParser = require("cookie-parser");
const rateLimit = require("express-rate-limit");

// swaggerUI
const swaggerUi = require("swagger-ui-express");
const swaggerDocument = require("./swagger.json");
const DisableTryItOutPlugin = function () {
  return {
    statePlugins: {
      spec: {
        wrapSelectors: {
          allowTryItOutFor: () => () => false,
        },
      },
    },
  };
};
const options = {
  swaggerOptions: {
    plugins: [DisableTryItOutPlugin],
  },
};
let app = undefined;

/**
 * Connect to DB
 **/
if (config !== undefined) {
  const passport = require("./src/configuration/authStrategy");
  const session = require("./src/configuration/sessions");
  const User = require("./src/models/user");
  app = express();

  // Static marketing & docs pages
  app.get("/", (req, res) =>
    res.sendFile(path.join(__dirname, "public/index.html")),
  );

  // set static file to dist folder.
  app.use("", express.static(path.join(__dirname, "public")));
  app.use(
    "/nextgen",
    express.static(path.join(__dirname, "public/nextgen/browser")),
  );

  //API doc
  if (process.env.UREPORT_IS_DEMO !== "true") {
    app.use(
      "/api-docs",
      swaggerUi.serve,
      swaggerUi.setup(swaggerDocument, options),
    );
  }

  /**
   * sessions
   */

  // trust proxy: 1 assumes exactly ONE reverse proxy in front (nginx/ALB).
  // If multiple proxies sit in front, increase this value to match the proxy chain depth.
  app.set("trust proxy", 1);
  app.use(cookieParser());
  // This middleware will check if user's cookie is still saved in browser and user is not set, then automatically log the user out.
  // This usually happens when you stop your express server after login, your cookie still remains saved in the browser.
  app.use((req, res, next) => {
    if (req.cookies.user_sid && !req.session.user) {
      res.clearCookie("user_sid");
    }
    next();
  });

  app.use(session);
  app.use(passport.initialize());
  app.use(passport.session());

  /*
   * security guard
   */
  const helmet = require("helmet");
  app.use(helmet());

  /*
   * gzip response
   */
  const compression = require("compression");
  app.use(compression());

  /*
   * bodyParser
   */
  const bodyParser = require("body-parser");
  // /api/test/multi submits bulk test lists — needs higher limit
  app.use(
    "/api/test/multi",
    bodyParser.json({ limit: "50mb", type: "application/json" }),
  );
  app.use(
    bodyParser.json({
      limit: "5mb",
      type: "application/json",
    }),
  );
  app.use(
    bodyParser.urlencoded({
      parameterLimit: 1000,
      limit: "5mb",
      extended: true,
    }),
  );
  /*
   * loging
   */
  const morgan = require("morgan");
  const rfs = require("rotating-file-stream");
  const fs = require("fs");
  const logDirectory = path.join(__dirname, "log");
  // ensure log directory exists
  fs.existsSync(logDirectory) || fs.mkdirSync(logDirectory);

  app.use(
    morgan("dev", {
      skip: function (req, res) {
        return res.statusCode < 400;
      },
    }),
  );

  // log all requests to access.log
  app.use(
    morgan("combined", {
      stream: rfs("access.log", {
        interval: "1d", // rotate daily
        path: logDirectory,
      }),
    }),
  );

  /*
   * Middle ware
   */
  const Dashboard = require("./src/models/dashboard");

  var isShareTokenMid = async (req, res, next) => {
    const authHeader = req.headers["authorization"];
    if (authHeader && authHeader.startsWith("Bearer ")) {
      const token = authHeader.slice(7);
      try {
        const dashboard = await Dashboard.findOne({
          share_token: token,
        }).exec();
        if (dashboard) {
          req.sharedDashboard = dashboard;
          return next();
        }
      } catch (err) {
        return next(err);
      }
    }
    return res.status(401).json({ message: "Invalid or missing share token." });
  };

  var isAuthenticatedMid = async (req, res, next) => {
    // Detect kicked session
    if (req.session && req.session.terminated) {
      req.session.destroy(() => {});
      return res.status(401).json({
        code: "SESSION_TERMINATED",
        message: "Signed out — another login was detected.",
      });
    }
    const authHeader = req.headers["authorization"];
    if (authHeader && authHeader.startsWith("Bearer ")) {
      const token = authHeader.slice(7);
      try {
        const user = await User.findOne({
          apiToken: token,
          status: "active",
        }).exec();
        if (user) {
          req.user = user;
          return next();
        }
      } catch (err) {
        return next(err);
      }
      return res.status(401).json({ message: "Invalid or expired API token." });
    }
    if (req.isAuthenticated()) return next();
    res.redirect("/api/unauthorized");
  };

  // skip authorization if it is test environment
  if (process.env.NODE_ENV !== "test") {
    app.use("/api/test", isAuthenticatedMid);
    app.use("/api/test_relation", isAuthenticatedMid);
    app.use("/api/user", isAuthenticatedMid);
  }
  app.use("/api/build", isAuthenticatedMid);
  app.use("/api/investigated_test", isAuthenticatedMid);
  app.use("/api/dashboard", isAuthenticatedMid);
  app.use("/api/setting", isAuthenticatedMid);
  app.use("/api/assignment", isAuthenticatedMid);
  app.use("/api/tracking", isAuthenticatedMid);
  app.use("/api/quarantine", isAuthenticatedMid);
  app.use("/api/insights", isAuthenticatedMid);
  app.use("/api/audit", isAuthenticatedMid);

  // Block mutating API requests for all users on demo instance.
  // Demo is read-only — no signups allowed, only the demo account can log in.
  // PUT/PATCH/DELETE are always writes; POST needs finer control because many
  // read endpoints (filter, search, aggregate, pagination) use POST.
  if (process.env.UREPORT_IS_DEMO === "true") {
    const DEMO_ALWAYS_BLOCKED_METHODS = new Set(["PUT", "PATCH", "DELETE"]);
    const DEMO_PATH_WHITELIST = ["/login", "/logout"];

    // Explicit list of read-only POST paths (req.path is relative to /api).
    // All other POSTs are treated as writes and blocked.
    const DEMO_POST_ALLOWED = new Set([
      "/build/status/latest",
      "/build/filter",
      "/build/entity/recommend",
      "/build/entity/others",
      "/build/total",
      "/build/purge/calculate",
      "/build/search",
      "/test/filter",
      "/test/filter/all",
      "/test/aggregate/stable",
      "/test/aggregate/unstable",
      "/test/aggregate/trend",
      "/test/aggregate/single/history",
      "/test/aggregate/by/failure",
      "/investigated_test/total",
      "/investigated_test/filter",
      "/test_relation/total",
      "/test_relation/filter",
      "/user/total",
      "/user/search",
      "/analytics/top-failures",
      "/analytics/slowest-tests",
      "/analytics/pass-rate-history",
      "/analytics/build-duration-history",
      "/analytics/global-top-failures",
      "/analytics/global-unstable-count",
      "/audit/filter",
      "/audit/admin/filter",
      "/setting/filter",
      "/assignment/search",
      "/assignment/filter",
      "/quarantine/filter",
      "/admin/db/estimate/before-date",
      "/admin/db/estimate/strip-steps",
      "/admin/db/estimate/by-lane",
    ]);

    // Read-only POST paths with dynamic segments (pagination, history, AI analysis).
    const DEMO_POST_ALLOWED_PATTERNS = [
      /^\/build\/\d+\/\d+\/?$/,             // build pagination
      /^\/investigated_test\/\d+\/\d+\/?$/, // investigated_test pagination
      /^\/test_relation\/\d+\/\d+\/?$/,     // test_relation pagination
      /^\/user\/\d+\/\d+\/?$/,              // user pagination
      /^\/test\/history\//,                 // test history by uid
      /^\/test\/find\/test\//,              // find test by id
      /^\/ai\/analyze-test\//,              // AI analysis (read-only)
    ];

    app.use("/api", (req, res, next) => {
      if (!req.isAuthenticated()) return next();
      if (DEMO_PATH_WHITELIST.includes(req.path)) return next();

      const isPostAllowed =
        DEMO_POST_ALLOWED.has(req.path) ||
        DEMO_POST_ALLOWED_PATTERNS.some((p) => p.test(req.path));

      const isBlocked =
        DEMO_ALWAYS_BLOCKED_METHODS.has(req.method) ||
        (req.method === "POST" && !isPostAllowed);

      if (isBlocked) {
        return res
          .status(403)
          .json({ message: "Demo mode: write operations are disabled." });
      }
      next();
    });
  }

  app.get("/api/unauthorized", (req, res) => {
    res.status(401);
    res.send(`You need to login first!`);
  });
  app.get("/api/authrequired", isAuthenticatedMid, (req, res) => {
    res.send(`You are login`);
  });

  /**
   * routing
   */
  const authenticate = require("./src/routes/authentication");
  const version = require("./src/routes/version");

  const dashboard = require("./src/routes/dashboard");
  const dashboardTemplate = require("./src/routes/dashboard_template");

  const setting = require("./src/routes/setting");
  const systemSetting = require("./src/routes/system_setting");
  const dbStats = require("./src/routes/db_stats");

  const build = require("./src/routes/build");
  const test = require("./src/routes/test");
  const audit = require("./src/routes/audit");
  const investigatedTest = require("./src/routes/investigated_test");
  const testRelation = require("./src/routes/test_relation");
  const preference = require("./src/routes/preference");
  const assignment = require("./src/routes/assignment");
  const user = require("./src/routes/user");
  const userFav = require("./src/routes/user_favorite");
  const analytics = require("./src/routes/analytics");
  const quarantine = require("./src/routes/quarantined_test");
  const insights = require("./src/routes/insights");
  const aiAnalysis = require("./src/routes/ai_analysis");
  const preset = require("./src/routes/preset");
  const mcp = require("./src/routes/mcp");

  // list of endpoints for readonly page
  const shared = require("./src/routes/shared/shared");

  // E2E / load-testing switch. A full Playwright run issues thousands of calls
  // from one IP and legitimately trips the per-IP limits (200 logins and 2000
  // API calls per 15 minutes), which then look like product failures.
  //
  // Guard rails: opt-in (defaults off), refused when NODE_ENV=production, and
  // never set in the shipped compose file.
  const isProduction = process.env.NODE_ENV === "production";
  const disabledRequested = process.env.UREPORT_DISABLE_RATE_LIMIT === "true";
  if (disabledRequested && isProduction) {
    console.warn(
      "[rate-limit] UREPORT_DISABLE_RATE_LIMIT=true is IGNORED because NODE_ENV=production — limits stay active",
    );
  }
  const rateLimitingDisabled = disabledRequested && !isProduction;
  if (rateLimitingDisabled) {
    console.warn(
      `[rate-limit] DISABLED via UREPORT_DISABLE_RATE_LIMIT=true (NODE_ENV=${process.env.NODE_ENV || "unset"}) — testing only`,
    );
  }
  const limiter = (options) =>
    rateLimitingDisabled ? (req, res, next) => next() : rateLimit(options);

  const loginLimiter = limiter({
    windowMs: 15 * 60 * 1000,
    max: process.env.UREPORT_IS_DEMO === "true" ? 30 : 200,
    standardHeaders: true,
    legacyHeaders: false,
  });
  const forgotLimiter = limiter({
    windowMs: 15 * 60 * 1000,
    max: 5,
    standardHeaders: true,
    legacyHeaders: false,
  });
  // General API rate limiter — catch-all to prevent bulk scraping/spam
  const apiLimiter = limiter({
    windowMs: 15 * 60 * 1000,
    max: 2000,
    standardHeaders: true,
    legacyHeaders: false,
  });
  // Share token endpoints — no session auth, limit brute-force attempts
  const sharedLimiter = limiter({
    windowMs: 15 * 60 * 1000,
    max: 120,
    standardHeaders: true,
    legacyHeaders: false,
  });
  app.use("/api/login", loginLimiter);
  app.use("/api/forgot", forgotLimiter);
  app.use("/api/reset", forgotLimiter);
  app.use("/api", apiLimiter);
  app.use("/api/shared", sharedLimiter);
  app.use("/api", version);
  app.use("/api", authenticate);
  app.use("/api/setting", setting);
  app.use("/api/system/setting", isAuthenticatedMid);
  app.use("/api/system/setting", systemSetting);
  app.use("/api/admin/db", isAuthenticatedMid);
  app.use("/api/admin/db", dbStats);
  app.use("/api/build", build);
  app.use("/api/test", test);
  app.use("/api/audit", audit);
  app.use("/api/investigated_test", investigatedTest);
  app.use("/api/test_relation", testRelation);
  app.use("/api/dashboard", dashboard);
  app.use("/api/template", isAuthenticatedMid);
  app.use("/api/template", dashboardTemplate);
  app.use("/api/assignment", assignment);
  app.use("/api/user", user);
  app.use("/api/user/preference", preference);
  app.use("/api/user/favorite", userFav);
  app.use("/api/analytics", isAuthenticatedMid);
  app.use("/api/analytics", analytics);
  app.use("/api/quarantine", quarantine);
  app.use("/api/insights", insights);
  app.use("/api/preset", isAuthenticatedMid);
  app.use("/api/preset", preset);
  app.use("/api/ai", isAuthenticatedMid);
  app.use("/api/ai", aiAnalysis);
  app.use("/mcp", isAuthenticatedMid, mcp);

  app.use("/api/shared", isShareTokenMid);
  app.use("/api/shared", shared);

  // Angular SPA fallback - must be after API routes
  app.get("/nextgen/*", (req, res) => {
    res.sendFile(path.join(__dirname, "public/nextgen/browser/index.html"));
  });

  // Public dashboard share links served by the nextgen SPA
  app.get("/public/dashboard/:token", (req, res) => {
    res.sendFile(path.join(__dirname, "public/nextgen/browser/index.html"));
  });

  // Init license state from DB after mongoose connects
  const { initLicense, startLicenseRefresh } = require("./src/utils/license");
  const applyAuditTTL = require("./src/utils/apply_audit_ttl");
  const SystemSetting = require("./src/models/system_setting");
  const mongoose = require("mongoose");

  const initAuditTTL = () => {
    SystemSetting.findOne({ name: "SYSTEM_SETTING" }).exec((err, setting) => {
      if (!err && setting && setting.audit_retention_days) {
        applyAuditTTL(setting.audit_retention_days);
      }
    });
  };

  if (mongoose.connection.readyState === 1) {
    initLicense(() => console.log("License initialized"));
    initAuditTTL();
    if (process.env.NODE_ENV !== "test") startLicenseRefresh();
  } else {
    mongoose.connection.once("open", () => {
      initLicense(() => console.log("License initialized"));
      initAuditTTL();
      if (process.env.NODE_ENV !== "test") startLicenseRefresh();
    });
  }

  // Plugin system — load any installed enterprise plugins
  const pluginLoader = require("./src/lib/plugin_loader");
  const pluginRoutes = require("./src/routes/plugins");
  pluginLoader.init(app, mongoose);
  pluginLoader.loadAll();
  app.use("/api/plugins", isAuthenticatedMid, pluginRoutes);

  app.use(function (err, req, res, next) {
    if (res.headersSent) {
      return next(err);
    }
    // Client cancelled the request — stream destroyed before body-parser could read it
    if (err && err.type === "stream.not.readable") {
      if (!res.headersSent) res.end();
      return;
    }
    // Malformed ids (not 24 hex chars) are a client mistake, not a server fault
    if (
      err &&
      (err.name === "CastError" ||
        /a single String of 12 bytes or a string of 24 hex characters/.test(err.message || ""))
    ) {
      return res.status(400).json({ error: err.path ? `Invalid ${err.path}` : "Invalid id" });
    }
    console.error("Internal Error:", err);
    if (err && err.name === "ValidationError") {
      if (!res.headersSent) res.status(500).json({ error: err });
      return;
    }
    if (!res.headersSent) {
      res.status(500).json({ error: "Internal server error" });
    }
  });
} else {
  console.error("Cannot find configuration file, Server will not be started.");
}

module.exports = app;
