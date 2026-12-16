require "../factory"

module Lustra::Model::HasFactory
  macro included # In Lustra::Model
    macro included # In RealModel
      POLYMORPHISM_SETTINGS = {} of Nil => Nil

      class_getter? polymorphic : Bool = false

      # Add linking between classes for the EventManager triggers
      macro inherited
        Lustra::Model::EventManager.add_inheritance(\\{{@type.superclass}}, \\{{@type}})
      end
    end
  end

  # :nodoc:
  macro __default_factory__
    Lustra::Model::Factory.add({{ @type.stringify }}, ::Lustra::Model::Factory::SimpleFactory({{ @type }}).new)
  end

  # :nodoc:
  # Define a simple model factory which is litteraly just a
  # delegate to the constructor.
  macro __register_factory__
    {% unless POLYMORPHISM_SETTINGS[:through] %}
      __default_factory__
    {% end %}
  end

  # Define a polymorphic factory, if the model is tagged as polymorphic
  macro polymorphic(through = "type")
    {% POLYMORPHISM_SETTINGS[:through] = through %}

    column {{ through.id }} : String

    before(:validate) do |model|
      model = model.as(self)
      model.{{ through.id }} = model.class.name
    end

    macro finished
      # :nodoc:
      def self.__counter_types__(&)
        types = [] of String
        \{% for model in [@type] + @type.all_subclasses %}
          \{% unless model.abstract? %}
            if \{{model}}.connection == connection && \{{model}}.full_table_name == full_table_name && yield \{{model}}.name
              types << \{{model}}.name
            end
          \{% end %}
        \{% end %}
        { {{ through.id.stringify }}, types }
      end
    end

    def self.polymorphic?
      true
    end

    Lustra::Model::Factory.add(
      "{{ @type }}",
      Lustra::Model::Factory::PolymorphicFactory({{ @type }}).new({{ through.id.stringify }})
    )

    macro inherited
      Lustra::Model::Factory.add(
        "\{{@type}}",
        Lustra::Model::Factory::SimpleFactory(\{{@type}}).new
      )
    end
  end
end
