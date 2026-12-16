module Lustra::Model::HasScope
  macro included
    macro included
      # Each model collection includes the nearest default scope.
      module DefaultScope
      end
    end

    # A scope allow you to filter in a very human way a set of data.
    #
    # Usage:
    #
    # ```
    # scope("admin") { where({role: "admin"}) }
    # ```
    #
    # for example, instead of writing:
    #
    # ```
    # User.query.where { (role == "admin") & (active == true) }
    # ```
    #
    # You can write:
    #
    # ```
    # User.admin.active
    # ```
    #
    # Scope can be used for purposes other than filtering (e.g. ordering),
    # but I would not recommend it.
    macro scope(name, &block)
      \{% parameters = "" %}
      \{% for arg, idx in block.args %}
        \{% parameters = parameters + "*" if (block.splat_index && idx == block.splat_index) %}
        \{% parameters = parameters + "#{arg}" %}
        \{% parameters = parameters + ", " unless (idx == block.args.size - 1) %}
      \{% end %}
      \{% parameters = parameters.id %}

      def self.\{{name.id}}(\{{parameters}})
        query.\{{name.id}}(\{{parameters}})
      end

      macro finished
        class Collection
          def \{{name.id}}(\{{parameters}})
            \{{yield}}

            return self
          end
        end
      end
    end

    # Define a default scope that will be automatically applied to all queries.
    # Useful for soft deletes, multi-tenancy, or any filter that should always apply.
    #
    # **Warning:** Default scopes can be confusing as they're implicit.
    # Use sparingly and document clearly.
    #
    # Usage:
    #
    # ```
    # class Post
    #   include Lustra::Model
    #
    #   column deleted_at : Time?
    #
    #   default_scope { where { deleted_at.null? } }
    # end
    #
    # Post.query       # SELECT * FROM posts WHERE deleted_at IS NULL
    # Post.query.first # Also applies default scope
    # ```
    #
    # To bypass default scope, use `unscoped`:
    #
    # ```
    # Post.query.unscoped       # SELECT * FROM posts (no default scope)
    # Post.query.unscoped.count # Works with any query method
    # ```
    macro default_scope(&block)
      module DefaultScope
        def __apply_default_scope__
          \{{yield}}
          return self
        end

        # Start a new query without the default scope, preserving the model type.
        def unscoped
          item_class.__build_query__(scoped: false)
        end
      end
    end
  end
end
