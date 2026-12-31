# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `Bytes` model columns support PostgreSQL `bytea`, nullable values, binary predicates, and Base64 JSON input and output.
- `PG::Range` model columns support integer, numeric, and timestamp ranges. They accept Crystal ranges and PostgreSQL range strings and preserve empty ranges, unbounded ends, and bound inclusivity.
- `JSON::Any` model columns accept JSON-serializable Crystal collections such as hashes, arrays, and named tuples.
- `Model.insert`, `insert_all`, `upsert`, and `upsert_all` support affected-row counts and typed `RETURNING` results. All four methods bypass model validations and callbacks. Supply timestamps explicitly or use database defaults.
- `insert` and `insert_all` skip duplicates by default. On conflict, `upsert` and `upsert_all` can update the existing row, skip it, or apply a custom update with `Lustra::SQL.unsafe`.
- `Collection#update_all` and `Collection#delete_all` accept typed PostgreSQL `RETURNING` projections.
- Associations support polymorphic `has_many ..., as:`, union targets in `belongs_to ..., polymorphic: true`, and concrete aliases with `polymorphic_type:`. Polymorphic associations support eager loading.
- Queries can filter by association presence with `where.associated` and `where.missing`, and select related record counts with `with_count`. For polymorphic `belongs_to` associations, these methods require a concrete alias declared with `polymorphic_type:`.
- Records returned by `has_many` and `has_one` know their parent, like the automatic `inverse_of` in Rails: `user.posts.first!.user` returns `user` itself without a query. A `belongs_to` with `touch:` still loads its own copy.
- Added `saved_changes`, `saved_changes?`, and `saved_change_to_attribute?`, as in Rails. They return what the last save wrote, also in `after` callbacks.
- Added `Lustra::SQL.notify(channel, payload)`, which sends a PostgreSQL notification.
- `Bool` columns define a predicate method, as in Rails: `column active : Bool` adds `active?`, which returns `false` for `nil`. An existing method with this name is kept.
- Added `Model#modified?`, which returns `true` for new records and records with unsaved changes.
- Added typed `Collection#sum` and the `after?` and `before?` expression predicates.
- Added the `db dump` and `db load` CLI commands. `db dump` writes the schema and the applied migrations, without other data, to `src/db/structure.sql`. `db load` loads that file into an empty database. Use `--file` to select a different file. Both commands use the default connection and need `pg_dump` and `psql` on `PATH`.
- Added `disable_ddl_transaction!` for migrations, as in Rails. It runs a migration outside a transaction, for example for `CREATE INDEX CONCURRENTLY`.
- Only one process at a time can run migrations on a database. A second one raises `Lustra::Migration::ConcurrentMigrationError`, as in Rails.

### Changed

- `Lustra::Model::CollectionBase` is now an abstract class. Create collections with `Model.query`, not with `CollectionBase(Model).new`.
- **Breaking:** `query[0..1]` returns two records, like an array. Before, it returned one. Use `query[0...1]` for the old result. Ranges without a begin or an end, such as `query[3..]`, also work.
- `migrate` leaves the views as they are when no migration is pending. A new or changed view needs a migration, which can be empty, to take effect. Before, each `migrate` dropped and rebuilt all views, also materialized views.
- Migrations quote column names, so `create_table` and the column helpers accept reserved words such as `order`. PostgreSQL now keeps capital letters: `userId` was created as `userid` before.
- The message of `Lustra::SQL::Error` no longer contains the SQL, as in Rails, so the values of a query do not reach logs and error trackers. The SQL is in `error.sql`, and the debug log shows failed queries.
- **Breaking:** operations in a `dir.down { }` block run as written, as in Rails. Before, they ran in reverse order, and operations other than `execute` were reversed: `dir.down { add_column ... }` dropped the column.
- **Breaking:** the rollback of a migration raises `IrreversibleMigration` when `change` calls `execute` or `drop_constraint` without a direction, as in Rails. Before, the rollback ran the same SQL again. Put `execute` in a `dir.up { }` or `dir.down { }` block to allow the rollback.
- `new` and `build` mark the given columns of a new record as changed, as in Rails: `User.new({name: "Jane"}).changed?` returns `true`. Models created with `persisted: true` stay unchanged. `changes` returns `nil` as the old value of these columns.
- `set` and `update` convert named tuple values to the column type, as `new` does. A column given its current value stays unchanged, also when the values come from a hash.
- Use `Lustra::SQL::WriteValue` in place of `InsertQuery::Inserable` and `UpdateQuery::Updatable` for inserts and updates.
- `with_savepoint` now requires named arguments. Use `connection_name: "secondary"` to select a connection or `sp_name: :inner` to name a savepoint. Calls without arguments still work.
- The minimum supported Crystal version is 1.21.0. The `pg` dependency now tracks the `crystal-pg` master branch.
- `Collection#delete_all` returns the number of deleted rows. `Migration::Manager#max_version` returns the highest migration UID as `Int64?`.
- Transactions explicitly default to `READ COMMITTED`, regardless of the PostgreSQL session default. Explicit `REPEATABLE READ` and `SERIALIZABLE` requests use the requested isolation level.
- Connection pools disable prepared statement caching by default because Lustra renders values into query text. Set `prepared_statements_cache=true` in the connection URL to enable it.
- `increment` and `decrement` use the in-memory value. The persisted variants, `increment!` and `decrement!`, write the counter and retrieve its new value in one query. All four accept numeric amounts.
- Calling `to_json` directly on a byte slice encodes its raw bytes as Base64. Other slice types serialize as JSON arrays.
- `Collection#to_a` avoids an intermediate model array. Direct `has_many` creation and `find_or_create` on an existing record avoid redundant writes. A `belongs_to` configured with both `counter_cache` and `touch: true` updates both in one statement when creating a child.
- SQL execution errors include the original exception type. Model errors give more specific guidance for missing primary keys, read-only models, unknown associations, and relation mutations.

### Removed

- Removed the `with_values` option of `add_column`. PostgreSQL does not support it, so it always failed.
- Removed `Lustra::Model::Column#set`. Use `column.value = value`, and `column.dirty!` to mark a column as changed when the value is the same.
- Use `distance_from` in place of `distance_to` and `contained_by?` in place of `within?`. Use `within_distance?` for both `within_radius?` and `nearest_to?`. It includes points at the specified distance.
- Removed `Lustra::SQL.add_connection(name, url)` and `CollectionBase#add`. Use `Lustra::SQL.init(name, url)` and `collection << item`.
- Removed the unused `polymorphic_unknown_class` and `order_by_error_invalid_order` helpers from `Lustra::ErrorMessages`.
- Removed the unused `Lustra::Util.hash_union` method and `Lustra::Util.to_proc` macro.
- Removed the unused cache helpers `CollectionBase#cached`, `QueryCache#with_cache` and `QueryCache#clear`.
- Removed the ignored `fetch_columns` argument from `with_*` methods for direct `has_many` and `has_one` associations. These methods always fetch the attributes needed for eager loading.
- Removed the ignored `has_many` options `polymorphic:` and `foreign_key_type:`. Use `as:` for direct polymorphic associations.
- Removed `CollectionBase#flag_as_polymorphic!`. Collections now use the factory registered by the model's `polymorphic` declaration for all row reads.
- Removed the unused `Model.columns` accessor. Use `Model.schema_description.columns` for database columns or `Model.query.columns` for the query projection.
- Removed the ignored `no_cache` option from all associations and the ignored `autosave`, `polymorphic` and `foreign_key_type` options from `has_one`. Pass all options to `belongs_to` and `has_many` by name.
- Removed `rollback(to)`. Use `rollback` for the innermost savepoint or `rollback_transaction` for the entire transaction.
- Removed the expression method `between`. Use `between?` instead.
- Removed `Lustra::Expression::Node::NotBetween`. Use `not(column.between?(a, b))` instead.
- Removed the unused `Lustra::CLI::Generator` registration API, including `.add`, `.[]`, `.[]?` and `.generators`.
- Removed the unused `Lustra::SQL::ExecutionError` class.
- Removed the deprecated condition-based `Collection#find` and `Collection#find!` overloads. Use `find_by` and `find_by!` for conditions. Primary-key lookup still uses `find` and `find!`.

### Fixed

- An error in an `after_commit` callback no longer skips the callbacks after it. All callbacks run, and then the first error is raised.
- The debug log shows the time of a query that takes more than a minute correctly: `01mn30s`, not `01.5mn30s`.
- `last`, `query[index]`, and `query[range]` keep the limit and the offset of the query, as in Rails. Before this fix, `limit(2).last` returned the last row of the table, and `offset(1)[0]` returned the first one. A negative index raises `ArgumentError`.
- The rollback of `add_exclusion_constraint` and `add_containment_check` drops the constraint. Before this fix, it tried to add the constraint again and failed.
- `create_table` with a `schema` creates its indexes and full-text search in that schema. Before this fix, the migration failed.
- A migration with `full_text_searchable` can be rolled back. Before this fix, the rollback always failed.
- `add_full_text_searchable` compiles, and it works on a table that has rows.
- Full-text `search` accepts any text. Before this fix, a word that ended with a backslash, or an empty quoted word, raised a database error.
- A nilable `JSON::Any` column set to `nil` is now saved as SQL `NULL`, as in Rails. Before this fix, it was saved as a JSON `null`. Use `JSON::Any.new(nil)` to save a JSON `null`.
- Nilable columns of a `json_serializable_converter` type accept `nil` and load NULL values. Before this fix, they raised an error.
- Conditions with `?` raise an error when the number of values is wrong, as in Rails. Before this fix, extra values were ignored.
- Named values in conditions work next to a time such as `'10:30'`. As in Rails, a name cannot start with a digit, and `\\:` writes a colon that is not a name.
- `raw` without values keeps the text as it is, so it can contain the PostgreSQL `?` operator.
- A list that contains `nil` now matches NULL rows, as in Rails: `where(name: ["Jane", nil])`. Before this fix, it did not find these rows, and `where.not` with such a list found no rows.
- Times keep their microseconds when they are saved or used in a condition. Before this fix, they were cut to milliseconds, so `where(created_at: user.created_at)` could find no rows.
- A nilable `Crypto::Bcrypt::Password` or `Lustra.enum` column set to `nil` is now saved as SQL `NULL`. Before this fix, it was saved as an empty string: the password made the record impossible to load, and PostgreSQL rejected the enum.
- `Lustra::Interval.new(Time::Span)` no longer counts the fraction of a second twice. Before this fix, `1.5.seconds` became 2 seconds.
- Raw conditions are now enclosed in parentheses. Before this fix, `where("a = 1 OR b = 2").where(c: 3)` ignored the second condition for some rows, also in `update_all`, `delete_all`, `having`, and `where.not`.
- `changes` compiles for models with custom converter types. It returns the database form of these values.
- `Model#reset` accepts a hash with symbol keys. It did not compile before.
- The migration manager now rejects duplicate migration IDs before it accesses the database. The error lists each duplicate ID once.
- `migrate rollback` now rolls back the last remaining migration and does nothing when no migrations are applied. A count equal to or greater than the number of applied migrations rolls them all back.
- `Migration::Manager#apply_to` now counts negative versions from applied migrations. For example, `apply_to(-1)` rolls back the highest applied migration ID and leaves pending migrations untouched.
- The migration log now shows `Direction.Down` when a migration is rolled back. Before this fix, it always showed `Direction.Up`.
- Polymorphic queries now use the configured schema, connection and default scope. Subclasses inherit these settings unless they override them. `unscoped` keeps the model type filter.
- `reset_counters` now combines counts from all requested child models and associations that share a counter column. It counts each foreign key on a given table once per counter, regardless of argument order.
- Model callbacks now run at every inheritance level. Subclasses register their own association callbacks without repeating inherited callbacks.
- Associations declared on a subclass no longer appear on its parent or siblings. Subclasses still inherit parent associations and can override them by name.
- Subclasses with inherited `belongs_to` associations now compile when reloading records or clearing cached parents.
- Concrete polymorphic models now support subclasses in collection queries and association callbacks. The factory also loads concrete base records with the correct constructor.
- JSON deserialization now reads mapped database keys such as `OwnerKey` and assigns values to the corresponding model attributes.
- `any?` and `empty?` now preserve selected columns when checking for rows, so an offset after `DISTINCT` returns the correct result.
- Subclasses now include inherited columns in `changed?`, `changed` and `changes`. Successful saves clear the change flags on inherited columns.
- A `belongs_to` association named `parent` now compiles with `counter_cache` or `touch` enabled.
- Counter caches now require the parent and child to use the same connection. `reset_counters` counts rows in the child model's configured schema, even when other schemas have tables with the same name.
- `destroy` now decrements the counter for the parent stored on the deleted row, even when the child is stale or has an unsaved parent change.
- `has_many` and `has_one` joins now use the database column mapped to the owner's key.
- `unlink` on a `has_many through:` association now deletes the link using the join model's configured schema and connection.
- Copies of joined model queries now preserve the model's default column selection. Joined columns with the same name no longer overwrite model values.
- When a transaction or savepoint rolls back, saved models recover their previous persistence state, pending changes and built associations. You can retry the save after a deferred constraint fails at commit.
- Failed model saves and `destroy` calls that affect no rows now roll back related writes and discard their commit callbacks on the same connection. Earlier work in the caller's transaction is preserved.
- After a failed save, Lustra keeps only the associations queued for autosave before that attempt.
- Rolling back `delete` or `destroy` now restores the model's persisted state and pending changes.
- Adding two `Lustra::Interval` values now compiles and sums each interval component separately.
- `Collection#<<` and `Collection#unlink` now raise `Lustra::SQL::OperationNotPermittedError` when the collection does not support the operation.
- `has_many` now rejects `own_key:` without `through:` and `primary_key:` with `through:` at compile time.
- `Lustra::Interval` now preserves nonzero components in text and JSON strings. Zero intervals render as `0 seconds` in text, JSON and SQL.
- `with_savepoint` now releases the savepoint after rollback. If an exception leaves the block, Lustra rolls back its changes and discards its commit callbacks before raising the exception again.
- After `update_all`, `delete_all` or `destroy_all`, the collection and its parent association now read fresh rows. These operations invalidate the same association for all owners in the eager load.
- `first`, `last` and `fetch_first` now return `nil` for `limit(0)`. `last` also respects explicit `NULLS FIRST` and `NULLS LAST` ordering.
- Eager loading for direct `has_many` and `has_one` associations now uses the owner's key, including explicit `primary_key` attributes mapped to a different database column.
- Saving a child with a different `belongs_to` parent now decrements the old parent's counter cache and increments the new parent's counter cache. Optional associations also update the count when a parent is assigned or removed.
- When a model write affects no rows, `save`, `delete` and `destroy` return `false` and preserve pending changes. `save!` raises `Lustra::Model::InvalidError`. Direct column updates raise `Lustra::SQL::RecordNotFoundError`.
- `Model.import` now returns an empty array for an empty batch without inserting a row or calling the conflict handler.
- Successful model saves now run `after(:save)` once. If the callback raises, the model retains its pending changes for a retry.
- `Collection#update_all` and `Collection#delete_all` now respect joins, limits and offsets when the query targets the model's own table and the model has a single primary key. Low-level `to_update` and `to_delete` conversions on SQL queries reject these clauses with `Lustra::SQL::QueryBuildingError`.
- Bulk updates and deletes require a single unaliased target table. Queries with `DISTINCT`, `GROUP BY`, `HAVING`, `WITH`, `WINDOW` or locking clauses now raise `Lustra::SQL::QueryBuildingError`.
- Named connections are honored by model queries and callbacks, transactions and savepoints, table locks, inserts, cursor reads, bulk writes, aggregates, existence checks, and counters. Imports and association queries use the models' configured schemas. Lazy and eager loading of `has_many through:` associations also use the join model's schema.
- Concurrent fibers retain their own checked-out connections and transaction callbacks. Reinitializing a pool closes its idle predecessor and rejects replacement while connections are in use or being acquired. Connection retries cover checkout only, so connection loss cannot replay transaction bodies or writes.
- Failed transaction setup clears the local transaction state. `after_commit` runs only after PostgreSQL confirms the commit, and a server-side rollback at commit time raises `Lustra::SQL::Error`. Rolling back to a savepoint discards callbacks registered for the reverted work.
- Cursor reads close the cursor on completion, early exit, and callback failure. Cursor batch sizes and pagination page sizes must be positive. Pagination uses integer arithmetic for large offsets and counts.
- Skipped inserts leave the model unpersisted with its pending values and skip success callbacks. `save` and `save_with_associations` return `false`, while `save!` raises `Lustra::Model::InvalidError`. A rolled-back create callback restores the model state so the insert can be retried.
- Model builders and direct column updates apply column converters. Direct updates and persisted counter operations preserve unrelated unsaved changes. Counter writes handle string primary keys safely.
- Changing a `belongs_to` key or polymorphic type invalidates a cached parent, and assigning `nil` clears a nullable association. Appending a persisted record to a direct `has_many` saves the new foreign key.
- Through associations deduplicate targets while ordering and paginating by target columns, selected aliases, or source expressions. Ordered plucks preserve grouping and resolve fields in the source query. Ambiguous output names raise an error.
- Reused eager-loaded queries refresh their association caches. Eager loading and `Collection#ids` preserve computed selections needed by the query. Copied queries have independent hooks and `OR` predicates, and copied association collections retain their write behavior.
- Collection finders, accessors, and low-level first-row queries restore temporary filters, ordering, limits, and offsets after fetching. The NamedTuple overload of `Collection#create!` raises `Lustra::Model::InvalidError` on failure.
- `count` counts the selected rows while preserving grouping and projections, and removes ordering that does not affect the result. Aggregates preserve the row selection made by limits, offsets, and `DISTINCT ON`, and accept `Lustra::SQL::Column` for source expressions where projection changes are supported. `exists?` respects `LIMIT 0`.
- Window clauses render in the correct position and quote named windows. Structured SELECT and FROM aliases and plain CTE names are quoted. Scalar subqueries interpolate as parenthesized SQL.
- Bulk inserts align values by column name and reject mismatched rows. The zero-argument insert builder supports fluent `into` and valid default inserts. Block-based conflict predicates retain explicit index targets.
- SQL expressions render nonfinite floats and nested negation correctly. JSONB key operators handle empty arrays, and empty `in_order_of` lists preserve the existing order.
- View recreation drops dependents first, detects dependency cycles, and honors schema names. Materialized view creation and deletion generate valid SQL.
- With registered views, `Migration::Manager#apply_all` now runs pending migrations as one transaction. If a migration or view recreation fails, Lustra restores the original views and migration history. Named connections commit independently.

## [v0.18.3] - 2026-06-11

### Fixed
- `pluck` and `pluck_col` no longer mutate the collection query or run eager-loading hooks.

## [v0.18.2] - 2026-06-10

### Fixed
- `Collection#any?` and `Collection#empty?` no longer mutate the collection query or run eager-loading hooks while checking for matching rows.

## [v0.18.1] - 2026-06-09

### Maintenance
- Maintenance release without new features.

## [v0.17.2] - 2026-05-08

### Added
- Collections/Queries: `in_order_of(column, values)` for custom-sequence ordering via a SQL `CASE` expression (e.g. `Post.query.in_order_of(:status, ["started", "enrolled", "completed"])`).

### Fixed
- SQL: `SelectQuery#to_a` now consumes and closes result sets inside the active connection checkout.

## [v0.17.1] - 2026-03-06

### Fixed
- `Lustra::SQL::ConnectionPool#with_connection`: when a fiber-cached connection raises `DB::ConnectionLost`, clear the cached connection before retrying so retries can acquire a fresh connection.

## [v0.17.0] - 2026-02-19

### Fixed
- `Lustra::SQL::ConnectionPool#with_connection`: use `DB::Database#retry`.

## [v0.16.3] - 2026-02-18
### Maintenance
- Internal improvements and optimizations


## [v0.16.2] - 2026-02-16

### Added
- Expression: added `true?` and `false?` predicate helpers for boolean expression nodes.

## [v0.16.1] - 2026-02-16

### Added
- Expression: Added `null?` predicate to the expression engine as syntactic sugar for `== nil` (e.g. `where { deleted_at.null? }` renders as `deleted_at IS NULL`).

## [v0.16.0] - 2026-01-16

### Added
- Migrations: `change_column_null` operation to toggle NULL constraints with optional default backfill.
- Migrations: `add_index` helper supports `using` (e.g., `gin`, `gist`, `btree`) for index type selection.
- Column comments: `add_column(..., comment: String?)` emits `COMMENT ON COLUMN` on creation.
- Column comments: `change_column_comment(table, column, to : String?)` and `change_column_comment(table, column, changes : NamedTuple(from: String?, to: String?))` for reversible comment changes.
- Models: `schema_description` to query table columns and indexes programmatically.
- Migrations: `change_column_default(table, column, default_or_changes)` to set, drop, or make column default changes reversible.
- Collections: `Collection.none` added; `Model.none`/`Model.find`/`Model.find_by` now reuse collection implementations to reduce duplication.
- Tests: additional specs covering collection helper methods and schema introspection.

### Deprecated
- Passing a NamedTuple and block to `find` is deprecated; prefer `find_by` or `Model.find(ids)` for ID arrays.

## [v0.15.0] - 2026-01-10

### Added
- `has_one` eager loading with `with_<relation>` now caches results and avoids N+1 queries

### Fixed
- `has_one` now works with target models that do not define a primary key.

## [v0.14.4] - 2026-01-06

### Fixed
- Aggregate functions (`sum`, `min`, `max`, `avg`, `agg`) now properly handle LIMIT and OFFSET by wrapping queries in subqueries, preventing invalid SQL generation.

## [v0.14.3] - 2026-01-06

### Fixed
- `limit` and `offset` methods now accept concrete integer types (`Int32 | Int64 | Nil`) instead of abstract `Int?` which caused compiler errors.

## [v0.14.2] - 2026-01-06

### Added
- `Model.none` returns an empty, chainable relation.

## [v0.14.1] - 2026-01-06

### Fixed
- Aggregate functions (`sum`, `min`, `max`, `avg`, `agg`) now correctly clear ORDER BY clauses to prevent meaningless SQL.

## [v0.14.0] - 2026-01-05

### Added
- **Range Support in WHERE/HAVING Clauses** - Full support for all Crystal range types with any comparable type (Int, Time, etc.):
  - Normal ranges: `where { age.in?(18..65) }` -> `BETWEEN 18 AND 65`
  - Exclusive ranges: `where { age.in?(18...65) }` -> `>= 18 AND < 65`
  - Endless ranges: `where { age.in?(18..) }` -> `>= 18`
  - Beginless ranges: `where { age.in?(..65) }` -> `<= 65`
  - Beginless exclusive: `where { age.in?(...65) }` -> `< 65`
  - Full range: `where { age.in?(...) }` -> `TRUE` (matches all values)
  - Works with Time ranges: `where { created_at.in?(start_time..end_time) }`
  - `between()` method also supports Time values: `where { created_at.between(start_time, end_time) }`

### Fixed
- `belongs_to` now correctly supports optional relations (`User?`) by making the foreign key nilable and skipping presence validation.

## [v0.13.0] - 2025-11-14
### Added
- **PostgreSQL Geometric Types** - Comprehensive support for all PostgreSQL geometric data types:
  - Point, Circle, Polygon, Box, Line, Path, LineSegment support through crystal-pg
  - Expression engine with natural syntax for spatial queries
  - Distance, containment, overlap, intersection, and positioning operations

## [v0.12.0] - 2025-10-13
### Added
- `update_all` - Bulk updates without loading models (bypasses validations and callbacks)
- `find_by` / `find_by!` - Convenient finder methods for ActiveRecord-style querying
- `find([ids])` - Multiple ID lookup with array of IDs
- `increment!` / `decrement!` - Atomic counter updates for thread-safe operations
- `update_column` / `update_columns` - Direct column updates without validations/callbacks
- `touch` - Update timestamps without running validations/callbacks
- `destroy` / `destroy_all` - Rails-compatible deletion with callbacks
- `default_scope` - Automatically apply filters to all queries (soft deletes, multi-tenancy)
- `query.unscoped` - Bypass default_scope when needed
- Attribute change tracking - `column.change`, `changes`, `changed` for auditing
- `ids` - Convenient shortcut for getting array of primary keys
- `explain` / `explain_analyze` - PostgreSQL query performance analysis

### Changed
- **BREAKING:** `delete` now skips callbacks (fast deletion)
- **BREAKING:** `destroy` triggers callbacks (safe deletion)
- **BREAKING:** Callback event renamed: `:delete` -> `:destroy`
- Use `before(:destroy)` and `after(:destroy)` instead of `before(:delete)` and `after(:delete)`

### Dedication
- In memory of cat Sviatoslav (26.04.2023 - 13.10.2025) 💔😿

## [v0.11.0] - 2025-10-09
### Changed
- **BREAKING:** `or_where` -> `where.or` - Improved chaining syntax for OR conditions
- More consistent query builder API

## [v0.10.1] - 2025-10-09
### Fixed
- Fix model without primary_key support
- Improved handling of models that don't have primary keys defined

## [v0.10.0] - 2025-10-08
### Added
- Handle `append_operation` for has_many through relationships
- Prevent duplicate associations in relationships
- Join a relation using association name (auto-joins)
- Autosave functionality for associated models

### Improved
- Better association handling and relationship management
- Enhanced join operations with automatic detection

## [v0.9.0] - 2025-10-06
### Added
- Test callbacks implementation
- Counter cache functionality for associations
- Improved supported features documentation

### Changed
- **BREAKING:** Clear -> Lustra - Complete rebranding from Clear to Lustra
- Removed Kemal CLI generator (no longer supported)
- Enhanced join SQL construction with better specs

### Improved
- Better callback system with comprehensive testing
- Enhanced association features

## [v0.8.24] - 2025-09-26
### Added
- Touch functionality for belongs_to associations
- Automatic timestamp updates when parent records change

## [v0.8.23] - 2025-06-09
### Maintenance
- Internal improvements and optimizations

## [v0.8.22] - 2025-06-09
### Maintenance
- Internal improvements and optimizations

## [v0.8.21] - 2025-01-13
### Maintenance
- Internal improvements and optimizations

### Fixed
- Fix `Collection#each` method functionality

## [v0.8.20] - 2024-11-05
### Dependencies
- Use crystal-pg 0.29.0
- Use `::sleep(Time::Span)` instead of deprecated sleep methods

## [v0.8.19] - 2024-04-18
### Fixed
- Fix nested module support
- Better handling of nested Crystal modules

## [v0.8.18] - 2024-01-12
### Maintenance
- Internal improvements and optimizations

## [v0.8.17] - 2023-06-25
### Dependencies
- Use crystal-pg 0.27.0

## [v0.8.16] - 2023-06-25
### Fixed
- Fix specs implementation
- Fix migrations functionality

## [v0.8.15] - 2022-11-28
### Added
- Add `Collection#find` with parameters
- Enhanced collection querying capabilities

## [v0.8.14] - 2022-11-27
### Maintenance
- Internal improvements

## [v0.8.13] - 2022-11-12
### Code Quality
- Avoid using `not_nil!` for better null safety
- Add comprehensive specs
- Refactoring - major code improvements
- Refactor relations system

## [v0.8.12] - 2022-11-08
### Maintenance
- Version bump and internal improvements

## [v0.8.11] - 2022-10-10
### Maintenance
- Internal improvements and optimizations

## [v0.8.10] - 2022-06-21
### Maintenance
- Internal improvements and optimizations

## [v0.8.9] - 2022-01-27
### Dependencies
- Bump PostgreSQL dependency version

## [v0.8.8] - 2022-01-07
### Added
- Support Crystal 1.3 compatibility
- Updated for latest Crystal language features

## [v0.8.7] - 2021-10-14
### Maintenance
- Internal improvements and optimizations

## [v0.8.6] - 2021-09-09
### Maintenance
- Internal improvements and optimizations

## [v0.8.5] - 2021-07-18
### Maintenance
- Internal improvements and optimizations

## [v0.8.4] - 2021-06-28
### Maintenance
- Internal improvements and optimizations

## [v0.8.2] - 2021-03-23
### Maintenance
- Internal improvements and optimizations

## [v0.8.1] - 2021-02-16 - "Fork"
### Added
- Initial fork from Clear ORM
- GitHub workflow implementation
- CI/CD pipeline setup
- PostgreSQL client integration

### Infrastructure
- Add GitHub Actions workflow
- Code formatting standards
- Database connection setup
- Remove Travis CI configuration
- Initial project cleanup

### Notes
- This marks the beginning of Lustra as an independent project, forked from Clear v0.8
- Established foundation for future development and Crystal compatibility

---

## Release Links

- [v0.17.1](https://github.com/crystal-garage/lustra/releases/tag/v0.17.2)
- [v0.17.1](https://github.com/crystal-garage/lustra/releases/tag/v0.17.1)
- [v0.17.0](https://github.com/crystal-garage/lustra/releases/tag/v0.17.0)
- [v0.16.3](https://github.com/crystal-garage/lustra/releases/tag/v0.16.3)
- [v0.16.2](https://github.com/crystal-garage/lustra/releases/tag/v0.16.2)
- [v0.16.1](https://github.com/crystal-garage/lustra/releases/tag/v0.16.1)
- [v0.16.0](https://github.com/crystal-garage/lustra/releases/tag/v0.16.0)
- [v0.15.0](https://github.com/crystal-garage/lustra/releases/tag/v0.15.0)
- [v0.14.4](https://github.com/crystal-garage/lustra/releases/tag/v0.14.4)
- [v0.14.3](https://github.com/crystal-garage/lustra/releases/tag/v0.14.3)
- [v0.14.2](https://github.com/crystal-garage/lustra/releases/tag/v0.14.2)
- [v0.14.1](https://github.com/crystal-garage/lustra/releases/tag/v0.14.1)
- [v0.14.0](https://github.com/crystal-garage/lustra/releases/tag/v0.14.0)
- [v0.13.0](https://github.com/crystal-garage/lustra/releases/tag/v0.13.0)
- [v0.12.0](https://github.com/crystal-garage/lustra/releases/tag/v0.12.0)
- [v0.11.0](https://github.com/crystal-garage/lustra/releases/tag/v0.11.0)
- [v0.10.1](https://github.com/crystal-garage/lustra/releases/tag/v0.10.1)
- [v0.10.0](https://github.com/crystal-garage/lustra/releases/tag/v0.10.0)
- [v0.9.0](https://github.com/crystal-garage/lustra/releases/tag/v0.9.0)
- [v0.8.24](https://github.com/crystal-garage/lustra/releases/tag/v0.8.24)
- [v0.8.23](https://github.com/crystal-garage/lustra/releases/tag/v0.8.23)
- [v0.8.22](https://github.com/crystal-garage/lustra/releases/tag/v0.8.22)
- [v0.8.21](https://github.com/crystal-garage/lustra/releases/tag/v0.8.21)
- [v0.8.20](https://github.com/crystal-garage/lustra/releases/tag/v0.8.20)
- [v0.8.19](https://github.com/crystal-garage/lustra/releases/tag/v0.8.19)
- [v0.8.18](https://github.com/crystal-garage/lustra/releases/tag/v0.8.18)
- [v0.8.17](https://github.com/crystal-garage/lustra/releases/tag/v0.8.17)
- [v0.8.16](https://github.com/crystal-garage/lustra/releases/tag/v0.8.16)
- [v0.8.15](https://github.com/crystal-garage/lustra/releases/tag/v0.8.15)
- [v0.8.14](https://github.com/crystal-garage/lustra/releases/tag/v0.8.14)
- [v0.8.13](https://github.com/crystal-garage/lustra/releases/tag/v0.8.13)
- [v0.8.12](https://github.com/crystal-garage/lustra/releases/tag/v0.8.12)
- [v0.8.11](https://github.com/crystal-garage/lustra/releases/tag/v0.8.11)
- [v0.8.10](https://github.com/crystal-garage/lustra/releases/tag/v0.8.10)
- [v0.8.9](https://github.com/crystal-garage/lustra/releases/tag/v0.8.9)
- [v0.8.8](https://github.com/crystal-garage/lustra/releases/tag/v0.8.8)
- [v0.8.7](https://github.com/crystal-garage/lustra/releases/tag/v0.8.7)
- [v0.8.6](https://github.com/crystal-garage/lustra/releases/tag/v0.8.6)
- [v0.8.5](https://github.com/crystal-garage/lustra/releases/tag/v0.8.5)
- [v0.8.4](https://github.com/crystal-garage/lustra/releases/tag/v0.8.4)
- [v0.8.2](https://github.com/crystal-garage/lustra/releases/tag/v0.8.2)
- [v0.8.1](https://github.com/crystal-garage/lustra/releases/tag/v0.8.1)
