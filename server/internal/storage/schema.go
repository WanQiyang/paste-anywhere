package storage

import (
	"database/sql"
	_ "embed"
	"fmt"
)

const schemaVersion = 3

//go:embed schema.sql
var schemaSQL string

// Only empty databases and the current schema are supported.
func initializeSchema(db *sql.DB) error {
	if _, err := db.Exec("PRAGMA foreign_keys=ON; PRAGMA busy_timeout=5000;"); err != nil {
		return err
	}
	var version int
	if err := db.QueryRow("PRAGMA user_version").Scan(&version); err != nil {
		return err
	}
	switch version {
	case schemaVersion:
		var missing string
		if err := db.QueryRow(`WITH required(name) AS (VALUES
			('users'),('devices'),('entries'),('blobs'),('entry_files'),('presence'),('push_tokens'),('server_status'))
			SELECT coalesce(group_concat(name, ', '), '') FROM required
			WHERE name NOT IN (SELECT name FROM sqlite_schema WHERE type='table')`).Scan(&missing); err != nil {
			return err
		}
		if missing != "" {
			return fmt.Errorf("不支持此数据库格式：缺少数据表 %s", missing)
		}
	case 0:
		var populated bool
		if err := db.QueryRow(`SELECT EXISTS(SELECT 1 FROM sqlite_schema WHERE name NOT GLOB 'sqlite_*')`).Scan(&populated); err != nil {
			return err
		}
		if populated {
			return fmt.Errorf("不支持此数据库格式：数据库非空且未指定版本")
		}
		tx, err := db.Begin()
		if err != nil {
			return err
		}
		defer tx.Rollback()
		if _, err = tx.Exec(schemaSQL); err != nil {
			return err
		}
		if _, err = tx.Exec(fmt.Sprintf("PRAGMA user_version=%d", schemaVersion)); err != nil {
			return err
		}
		if err = tx.Commit(); err != nil {
			return err
		}
	default:
		return fmt.Errorf("不支持此数据库格式：当前版本 %d，需要版本 %d", version, schemaVersion)
	}
	_, err := db.Exec("PRAGMA journal_mode=WAL;")
	return err
}
