import GRDB

/// Schema v1 (§4.2 / §4.3 of the implementation plan).
enum Schema {
    static func registerMigrations(_ migrator: inout DatabaseMigrator) {
        migrator.registerMigration("v1") { db in
            try db.execute(sql: v1)
            try db.execute(sql: "PRAGMA user_version = 1")
        }
    }

    static let v1 = """
    CREATE TABLE devices (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        uuid TEXT NOT NULL UNIQUE,
        name TEXT NOT NULL,
        platform TEXT NOT NULL CHECK (platform IN ('macos', 'ios', 'ipados')),
        is_current_device INTEGER NOT NULL DEFAULT 0,
        last_seen_at REAL NOT NULL
    );

    CREATE TABLE applications (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        app_key TEXT NOT NULL UNIQUE,
        bundle_id TEXT,
        executable_path TEXT,
        display_name TEXT NOT NULL,
        category TEXT
    );

    CREATE TABLE titles (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        value TEXT NOT NULL UNIQUE
    );

    CREATE TABLE paths (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        value TEXT NOT NULL UNIQUE,
        domain TEXT
    );

    CREATE TABLE projects (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        uuid TEXT NOT NULL UNIQUE,
        parent_id INTEGER REFERENCES projects(id) ON DELETE CASCADE,
        title TEXT NOT NULL,
        color_hex TEXT NOT NULL DEFAULT '#3B82F6',
        productivity_score REAL NOT NULL DEFAULT 1.0 CHECK (productivity_score BETWEEN 0.0 AND 1.0),
        hourly_rate REAL,
        is_billable INTEGER NOT NULL DEFAULT 0,
        is_archived INTEGER NOT NULL DEFAULT 0,
        sort_order INTEGER NOT NULL DEFAULT 0,
        created_at REAL NOT NULL,
        updated_at REAL NOT NULL
    );

    CREATE TABLE rules (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        uuid TEXT NOT NULL UNIQUE,
        project_id INTEGER REFERENCES projects(id) ON DELETE CASCADE,
        is_exclusion INTEGER NOT NULL DEFAULT 0 CHECK (is_exclusion IN (0, 1)),
        exclusion_action TEXT CHECK (exclusion_action IS NULL OR exclusion_action IN ('drop', 'redact_title')),
        priority INTEGER NOT NULL DEFAULT 0,
        match_mode TEXT NOT NULL DEFAULT 'all' CHECK (match_mode IN ('all', 'any')),
        conditions_json TEXT NOT NULL CHECK (json_valid(conditions_json)),
        is_enabled INTEGER NOT NULL DEFAULT 1,
        created_at REAL NOT NULL,
        updated_at REAL NOT NULL,
        CHECK (
            (is_exclusion = 1 AND project_id IS NULL AND exclusion_action IS NOT NULL) OR
            (is_exclusion = 0 AND project_id IS NOT NULL AND exclusion_action IS NULL)
        )
    );

    CREATE TABLE app_activities (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        device_id INTEGER NOT NULL REFERENCES devices(id),
        start_at REAL NOT NULL,
        end_at REAL NOT NULL,
        tz_offset_seconds INTEGER NOT NULL,
        application_id INTEGER NOT NULL REFERENCES applications(id),
        title_id INTEGER REFERENCES titles(id),
        path_id INTEGER REFERENCES paths(id),
        browser_profile TEXT,
        project_id INTEGER REFERENCES projects(id) ON DELETE SET NULL,
        is_project_locked INTEGER NOT NULL DEFAULT 0,
        is_idle INTEGER NOT NULL DEFAULT 0,
        source TEXT NOT NULL DEFAULT 'macos_tracker'
            CHECK (source IN ('macos_tracker', 'ios_screentime', 'call_detector', 'idle_resolved')),
        CHECK (end_at >= start_at),
        CHECK (end_at - start_at <= 900)
    );

    CREATE TABLE task_entries (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        uuid TEXT NOT NULL UNIQUE,
        device_id INTEGER NOT NULL REFERENCES devices(id),
        start_at REAL NOT NULL,
        end_at REAL NOT NULL,
        tz_offset_seconds INTEGER NOT NULL,
        title TEXT NOT NULL,
        notes TEXT,
        project_id INTEGER REFERENCES projects(id) ON DELETE SET NULL,
        billing_status TEXT NOT NULL DEFAULT 'unbilled'
            CHECK (billing_status IN ('unbilled', 'billed', 'non_billable')),
        source TEXT NOT NULL DEFAULT 'manual_timer'
            CHECK (source IN ('manual_timer', 'manual_entry', 'suggested_block', 'call_prompt', 'calendar', 'idle_prompt', 'mcp', 'applescript')),
        is_running INTEGER NOT NULL DEFAULT 0 CHECK (is_running IN (0, 1)),
        ai_generated INTEGER NOT NULL DEFAULT 0,
        created_at REAL NOT NULL,
        updated_at REAL NOT NULL,
        CHECK (end_at >= start_at)
    );

    CREATE TABLE app_metadata (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
    );

    CREATE TABLE sync_changelog (
        seq INTEGER PRIMARY KEY AUTOINCREMENT,
        entity_type TEXT NOT NULL,
        entity_uuid TEXT NOT NULL,
        operation TEXT NOT NULL CHECK (operation IN ('insert', 'update', 'delete')),
        payload_json TEXT,
        created_at REAL NOT NULL,
        synced_at REAL
    );

    CREATE INDEX idx_app_activities_range ON app_activities(start_at, end_at);
    CREATE INDEX idx_app_activities_project_range ON app_activities(project_id, start_at);
    CREATE INDEX idx_app_activities_source_range ON app_activities(source, start_at);
    CREATE INDEX idx_task_entries_range ON task_entries(start_at, end_at);
    CREATE UNIQUE INDEX idx_task_entries_single_running ON task_entries(is_running) WHERE is_running = 1;
    CREATE INDEX idx_projects_parent ON projects(parent_id);
    CREATE INDEX idx_rules_project ON rules(project_id);

    -- sync_changelog triggers (§4.2 note 7)
    CREATE TRIGGER trg_projects_ins AFTER INSERT ON projects BEGIN
        INSERT INTO sync_changelog(entity_type, entity_uuid, operation, created_at) VALUES ('project', NEW.uuid, 'insert', ((julianday('now') - 2440587.5) * 86400.0));
    END;
    CREATE TRIGGER trg_projects_upd AFTER UPDATE ON projects BEGIN
        INSERT INTO sync_changelog(entity_type, entity_uuid, operation, created_at) VALUES ('project', NEW.uuid, 'update', ((julianday('now') - 2440587.5) * 86400.0));
    END;
    CREATE TRIGGER trg_projects_del AFTER DELETE ON projects BEGIN
        INSERT INTO sync_changelog(entity_type, entity_uuid, operation, created_at) VALUES ('project', OLD.uuid, 'delete', ((julianday('now') - 2440587.5) * 86400.0));
    END;
    CREATE TRIGGER trg_rules_ins AFTER INSERT ON rules BEGIN
        INSERT INTO sync_changelog(entity_type, entity_uuid, operation, created_at) VALUES ('rule', NEW.uuid, 'insert', ((julianday('now') - 2440587.5) * 86400.0));
    END;
    CREATE TRIGGER trg_rules_upd AFTER UPDATE ON rules BEGIN
        INSERT INTO sync_changelog(entity_type, entity_uuid, operation, created_at) VALUES ('rule', NEW.uuid, 'update', ((julianday('now') - 2440587.5) * 86400.0));
    END;
    CREATE TRIGGER trg_rules_del AFTER DELETE ON rules BEGIN
        INSERT INTO sync_changelog(entity_type, entity_uuid, operation, created_at) VALUES ('rule', OLD.uuid, 'delete', ((julianday('now') - 2440587.5) * 86400.0));
    END;
    CREATE TRIGGER trg_task_entries_ins AFTER INSERT ON task_entries BEGIN
        INSERT INTO sync_changelog(entity_type, entity_uuid, operation, created_at) VALUES ('task_entry', NEW.uuid, 'insert', ((julianday('now') - 2440587.5) * 86400.0));
    END;
    -- Skip running-timer heartbeats: only end_at / updated_at move while is_running stays 1.
    CREATE TRIGGER trg_task_entries_upd AFTER UPDATE ON task_entries
    WHEN NOT (
        OLD.is_running = 1 AND NEW.is_running = 1
        AND OLD.start_at = NEW.start_at AND OLD.title = NEW.title
        AND OLD.notes IS NEW.notes AND OLD.project_id IS NEW.project_id
        AND OLD.billing_status = NEW.billing_status
    )
    BEGIN
        INSERT INTO sync_changelog(entity_type, entity_uuid, operation, created_at) VALUES ('task_entry', NEW.uuid, 'update', ((julianday('now') - 2440587.5) * 86400.0));
    END;
    CREATE TRIGGER trg_task_entries_del AFTER DELETE ON task_entries BEGIN
        INSERT INTO sync_changelog(entity_type, entity_uuid, operation, created_at) VALUES ('task_entry', OLD.uuid, 'delete', ((julianday('now') - 2440587.5) * 86400.0));
    END;
    """
}
