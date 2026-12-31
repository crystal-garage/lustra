# A column of a Model
# Provide some methods like:
#   - Persistence information (previous value, changed?)
#   - Raise error if we try to access the value of a field
#     which is not gathered through the query system (uninitialized column).
#     Or use the `get_def` to get with default value
class Lustra::Model::Column(T, C)
  include Lustra::ErrorMessages

  struct UnknownClass
  end

  UNKNOWN = UnknownClass.new

  @value : T | UnknownClass

  getter old_value : T | UnknownClass
  getter name : String
  getter? changed : Bool = false
  getter? has_db_default : Bool = false

  def initialize(@name : String, @value : T | UnknownClass = UNKNOWN, @has_db_default = false)
    @old_value = @value
  end

  # Returns the current value of this column.
  # If the value has never been initialized, throw an exception
  def value : T
    raise illegal_setter_access_to_undefined_column(@name) unless defined?
    @value.as(T)
  end

  # Return the database converted value using the converter
  def to_sql_value(default = nil) : Lustra::SQL::Any
    C.to_db(value(default))
  end

  # :nodoc:
  # `x` as `Model#changes` shows it: a type that is not a database type is converted.
  def change_value(x : T) : Lustra::SQL::Any
    x.is_a?(Lustra::SQL::Any) ? x : C.to_db(x)
  end

  # Returns the current value of this column or `default` if the value is undefined.
  def value(default : X) : T | X forall X
    defined? ? @value.as(T) : default
  end

  # If the column is dirty (e.g the value has been changed), return to the previous state.
  def revert
    if @value != @old_value && @old_value != UNKNOWN
      @changed = true
      @value = @old_value
    end

    @value
  end

  def reset_convert(x)
    reset convert_value(x)
  end

  def convert=(x)
    converted = convert_value(x)
    raise null_column_mapping_error(@name, T) unless converted.is_a?(T)

    self.value = converted
  end

  private def convert_value(x)
    C.to_column(x)
  rescue Lustra::Model::Converter::BytesConverter::InvalidBase64Error
    raise ArgumentError.new("Invalid Base64 for column '#{@name}'")
  end

  # Reset the current field.
  # Restore the `old_value` state to current value.
  # Reset the flag `changed` to false.
  def reset(x : T?)
    {% if T.nilable? %}
      @value = x.as(T)
    {% else %}
      raise null_column_mapping_error(@name, T) if x.nil?
      @value = x.not_nil!
    {% end %}

    @changed = false
    @old_value = @value
  end

  # :nodoc:
  def value=(x : UnknownClass)
    @value = UNKNOWN
    @changed = false

    @value
  end

  # Set the value of the column to the value `x`. If `x` is not equal to the old value, then the column `changed?`
  # flag is set to `true`.
  def value=(x : T)
    # `JSON::Any.new(nil) == nil` is true, but a JSON null is not an SQL NULL.
    @changed = @old_value != x || @old_value.nil? != x.nil?
    @value = x
  end

  # Return `true` if the value is an union of a Type with Nilable, `false` otherwise.
  def nilable?
    T.nilable?
  end

  # Inspect this column.
  # If a column is not loaded (e.g. not defined once), it will show "#undef".
  # If a column is dirty (e.g. change hasn't be saved), it will show a "*" after the value.
  def inspect
    if defined?
      @value.inspect + (changed? ? "*" : "")
    else
      "#undef"
    end
  end

  # :nodoc:
  def inspect(io)
    io << inspect
  end

  # Check whether the column is defined or not.
  def defined?
    UNKNOWN != @value
  end

  # :nodoc:
  def failed_to_be_present?
    !nilable? &&
      !defined? &&
      !has_db_default?
  end

  # Completely clear the column, remove both `value` and `old_value` and turning the column in a non-defined state.
  def clear
    self.value = UNKNOWN
    @old_value = UNKNOWN

    @changed = false

    self
  end

  # Reset `changed?` flag to `true`. See `Column(T)#clear_change_flag` for the counter part.
  def dirty!
    @changed = true
    self
  end

  # Reset `changed?` flag to `false`. See `Column(T)#dirty!` for the counter part.
  def clear_change_flag
    @changed = false
    @old_value = @value
    self
  end

  # Returns the change for this column as a tuple of {old_value, new_value}.
  # Returns `nil` if the column hasn't changed or if old_value is not defined.
  #
  # ```
  # user.email = "new@test.com"
  # user.email_column.change # => {"old@test.com", "new@test.com"}
  # user.name_column.change  # => nil (if not changed)
  # ```
  def change : Tuple(T, T)?
    return unless @changed
    return if @old_value.is_a?(UnknownClass)
    {@old_value.as(T), @value.as(T)}
  end
end
