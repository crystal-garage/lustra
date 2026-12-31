require "sync/mutex"

module Lustra::SQL::Transaction
  private class CommitStatement < PG::Statement
    def command_tag : String
      protocol = conn
      protocol.send_query_message(command)
      completion = protocol.expect_frame(PQ::Frame::CommandComplete)
      protocol.expect_frame(PQ::Frame::ReadyForQuery)
      completion.command
    rescue e : IO::Error
      raise DB::ConnectionLost.new(connection, cause: e)
    end
  end

  # Represents the different transaction isolation levels,
  #   as described in https://www.postgresql.org/docs/9.5/transaction-iso.html
  #
  #   ReadUncommitted is intentionally omitted because it falls back to
  #   ReadCommitted in PostgreSQL.
  enum Level
    ReadCommitted
    RepeatableRead
    Serializable

    # :nodoc:
    def to_begin_operation
      case self
      when ReadCommitted
        "BEGIN TRANSACTION ISOLATION LEVEL READ COMMITTED"
      when RepeatableRead
        "BEGIN TRANSACTION ISOLATION LEVEL REPEATABLE READ"
      else # Serializable
        "BEGIN TRANSACTION ISOLATION LEVEL SERIALIZABLE"
      end
    end
  end

  @@transaction_mutex = Sync::Mutex.new
  @@savepoint_uid : UInt64 = 0_u64
  @@commit_callbacks = Hash(DB::Connection, Array(DB::Connection ->)).new { [] of DB::Connection -> }

  # Check whether the current fiber/connection pair is in a transaction block.
  def in_transaction?(connection : String = "default")
    Lustra::SQL::ConnectionPool.with_connection(connection, &._in_transaction?)
  end

  # Enter a new transaction block for the current connection/fiber pair.
  # Defaults to ReadCommitted, independently of the PostgreSQL session default.
  # Pass Level::Serializable or Level::RepeatableRead explicitly when needed.
  # Serialization failures require retrying the entire transaction; Lustra does
  # not automatically retry them or replay the block after connection loss.
  # Nested calls reuse the outer transaction and its isolation level.
  #
  # Example:
  #
  # ```
  # Lustra::SQL.transaction do
  #   # do something
  #   Lustra::SQL.transaction do # Technically, this block does nothing, since we already are in a transaction
  #     rollback                 # < Roll back the outermost `transaction` block.
  #   end
  # end
  # ```
  #
  # See #with_savepoint for a stackable version using savepoints.
  #
  def transaction(connection : String = "default", level : Level = Level::ReadCommitted, &)
    Lustra::SQL::ConnectionPool.with_connection(connection) do |cnx|
      has_rollback = false

      if cnx._in_transaction?
        return yield(cnx) # In case we already are in transaction, we just ignore
      else
        cnx._in_transaction = true
        begin
          execute(connection, level.to_begin_operation)
          return yield(cnx)
        rescue e
          has_rollback = true
          is_rollback_error = e.is_a?(RollbackError) || e.is_a?(CancelTransactionError)
          execute(connection, "ROLLBACK --" + (is_rollback_error ? "normal" : "program error")) rescue cnx.close
          restore_saves(cnx)
          raise e unless is_rollback_error
        ensure
          cnx._in_transaction = false

          callbacks = @@transaction_mutex.synchronize { @@commit_callbacks.delete(cnx) }

          unless has_rollback
            commit_transaction(connection, cnx)

            # Remove the list from the global hash and execute after commit.
            # This prevents the proc from being called twice if a new Lustra
            # transaction is opened inside the `after_commit` block.
            run_commit_callbacks(callbacks, cnx) if callbacks
          end
        end
      end
    end
  end

  # The data is committed, so an error in one callback must not skip the others.
  private def run_commit_callbacks(callbacks, connection)
    error = nil

    callbacks.each do |callback|
      callback.call(connection)
    rescue e
      error ||= e
    end

    raise error if error
  end

  # Undo later saves first, including repeated saves of the same model.
  private def restore_saves(connection, count = 0)
    actions = connection._save_rollbacks
    while actions.size > count
      actions.pop.call
    end
  end

  private def commit_transaction(connection_name : String, connection : DB::Connection)
    tag = begin
      log_query("COMMIT") { CommitStatement.new(connection, "COMMIT").command_tag }
    rescue e
      # A server error rejects COMMIT. A lost response leaves its outcome unknown.
      cause = e.cause
      if cause.is_a?(PQ::PQError) && cause.field_message(:severity_unlocalized) == "ERROR"
        restore_saves(connection)
      end
      unless connection.closed?
        execute(connection_name, "ROLLBACK") rescue connection.close
      end
      raise e
    end

    # PostgreSQL returns a ROLLBACK command tag when COMMIT ends an aborted transaction.
    if tag == "ROLLBACK"
      restore_saves(connection)
      raise Lustra::SQL::Error.new("PostgreSQL rolled back the transaction instead of committing")
    end
    unless tag == "COMMIT"
      raise Lustra::SQL::Error.new("Unexpected PostgreSQL command tag for COMMIT: #{tag}")
    end
  ensure
    connection._save_rollbacks.clear
  end

  # Register a callback that fires once PostgreSQL confirms the commit.
  #
  # This can be used to send email or perform other tasks when you want to be
  # sure the data is committed in the database.
  #
  # ```
  # transaction do
  #   @user = User.find(1)
  #   @user.subscribe!
  #   Lustra::SQL.after_commit { Email.deliver(ConfirmationMail.new(@user)) }
  # end
  # ```
  #
  # If the transaction fails and rolls back, the callback won't be called.
  #
  # If a callback raises an error, the other callbacks still run. The first
  # error is raised after that.
  def after_commit(connection : String = "default", &block : DB::Connection -> Nil)
    Lustra::SQL::ConnectionPool.with_connection(connection) do |cnx|
      if cnx._in_transaction?
        @@transaction_mutex.synchronize { @@commit_callbacks[cnx] <<= block }
      else
        raise Lustra::SQL::Error.new("you need to be in transaction to add after_commit callback")
      end
    end
  end

  # Create a stackable transaction using savepoints.
  # Exceptions roll back the block and its commit callbacks before propagating.
  # Use `rollback` to resume after the block or `rollback_transaction` to cancel the whole transaction.
  #
  # ```
  # Lustra::SQL.with_savepoint do
  #   Lustra::SQL.with_savepoint(sp_name: :inner) do
  #     Lustra::SQL.rollback # Roll back only the inner block.
  #   end
  # end
  # ```
  def with_savepoint(*, connection_name : String = "default", sp_name : Symbolic? = nil, &)
    transaction(connection_name) do |cnx|
      save_count = cnx._save_rollbacks.size
      callback_count = @@transaction_mutex.synchronize do
        sp_name ||= "sp_#{@@savepoint_uid += 1}"
        @@commit_callbacks[cnx]?.try(&.size) || 0
      end
      execute(connection_name, "SAVEPOINT #{sp_name}")
      release = true
      begin
        yield
        nil
      rescue e
        release = false
        raise e if e.is_a?(CancelTransactionError) || cnx.closed?

        execute(connection_name, "ROLLBACK TO SAVEPOINT #{sp_name}")
        discard_savepoint_callbacks(cnx, callback_count)
        restore_saves(cnx, save_count)
        release = true
        raise e unless e.is_a?(RollbackError)
      ensure
        execute(connection_name, "RELEASE SAVEPOINT #{sp_name}") if release
      end
    end
  end

  private def discard_savepoint_callbacks(connection, count)
    @@transaction_mutex.synchronize do
      if callbacks = @@commit_callbacks[connection]?
        callbacks.pop(callbacks.size - count)
      end
    end
  end

  # Roll back the innermost `with_savepoint` block.
  # Outside a savepoint, roll back the entire transaction.
  def rollback
    raise RollbackError.new
  end

  # Roll back the entire transaction, even inside a savepoint.
  def rollback_transaction
    raise CancelTransactionError.new
  end
end
