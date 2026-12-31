module Lustra::SQL
  class Error < Exception
    # The SQL of the failed query. It contains the values, so take care when you
    # send it to a log or an error tracker.
    getter sql : String?

    def initialize(message : String? = nil, cause : Exception? = nil, @sql = nil)
      super(message, cause)
    end
  end

  class QueryBuildingError < Error; end

  class OperationNotPermittedError < Error; end

  class RecordNotFoundError < Error; end

  # Rollback the transaction or the last savepoint.
  class RollbackError < Error; end

  # Like rollback, but used into savepoint, it will revert completely the transaction
  class CancelTransactionError < Error; end
end
