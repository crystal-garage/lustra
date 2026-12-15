require "../spec_helper"
require "../data/example_models"

# Monkey patch of QueryCache
# For adding statistics
# during spec
class Lustra::Model::QueryCache
  class_getter cache_hitted : Int32 = 0

  def hit(relation_name, relation_value, klass : T.class) : Array(T) forall T
    @@cache_hitted += 1
    previous_def
  end

  def self.reset_counter
    @@cache_hitted = 0
  end
end

module CacheSpec
  class Owner
    include Lustra::Model

    self.table = "cache_owners"
    column owner_key : Int64, primary: true
    column code : String, column_name: "public_code"

    has_many items : CacheSpec::Item, foreign_key: :owner_key
    has_one item : CacheSpec::Item, foreign_key: :owner_key
    has_many coded_items : CacheSpec::Item, foreign_key: :owner_code, primary_key: :code
    has_one coded_item : CacheSpec::Item, foreign_key: :owner_code, primary_key: "code"
  end

  class Item
    include Lustra::Model

    self.table = "cache_items"
    primary_key
    column owner_key : Int64
    column owner_code : String
  end

  def self.with_owner_keys(&)
    temporary do
      Lustra::SQL.execute <<-SQL
        CREATE TABLE cache_owners (owner_key bigint PRIMARY KEY, public_code text UNIQUE);
        CREATE TABLE cache_items (id bigint PRIMARY KEY, owner_key bigint, owner_code text);
        INSERT INTO cache_owners VALUES (1, 'A'), (2, 'B'), (3, 'C');
        INSERT INTO cache_items VALUES (10, 1, 'B'), (20, 2, 'A');
        SQL
      yield
    end
  end

  def self.reinit
    reinit_example_models

    User.create! id: 101, first_name: "User 1"
    User.create! id: 102, first_name: "User 2"

    Category.create! id: 201, name: "Test"
    Category.create! id: 202, name: "Test 2"

    Post.create! id: 301, title: "post 301", published: true, user_id: 101, category_id: 201, content: "Lorem ipsum"
    Post.create! id: 302, title: "post 302", published: true, user_id: 102, category_id: 201, content: "Lorem ipsum"
    Post.create! id: 303, title: "post 303", published: true, user_id: 102, category_id: 202, content: "Lorem ipsum"
    Post.create! id: 304, title: "post 304", published: true, user_id: 101, category_id: 202, content: "Lorem ipsum"
  end

  describe "Lustra::Model" do
    context "cache system" do
      it "uses the owner's primary key when the child key has a different name" do
        with_owner_keys do
          owners = Owner.query.order_by(:owner_key)
          expected = owners.map { |owner| {owner.items.map(&.id), owner.item.try(&.id)} }
          expected.should eq([{[10], 10}, {[20], 20}, {[] of Int64, nil}])

          loaded = owners.with_items.with_item.to_a
          Lustra::Model::QueryCache.reset_counter
          loaded.map { |owner| {owner.items.map(&.id), owner.item.try(&.id)} }.should eq(expected)
          Lustra::Model::QueryCache.cache_hitted.should eq(6)
        end
      end

      it "uses the configured owner key for both the subquery and cache lookup" do
        with_owner_keys do
          owners = Owner.query.order_by(:owner_key)
          expected = owners.map { |owner| {owner.coded_items.map(&.id), owner.coded_item.try(&.id)} }
          expected.should eq([{[20], 20}, {[10], 10}, {[] of Int64, nil}])

          loaded = owners.with_coded_items.with_coded_item.to_a
          Lustra::Model::QueryCache.reset_counter
          loaded.map { |owner| {owner.coded_items.map(&.id), owner.coded_item.try(&.id)} }.should eq(expected)
          Lustra::Model::QueryCache.cache_hitted.should eq(6)
        end
      end

      it "refreshes the collection and its parent after a bulk update" do
        temporary do
          reinit
          user = User.query.where(id: 101).with_posts.with_categories.first!
          posts = user.posts
          posts.update_all(title: "Updated").should eq(2)
          posts.map(&.title).should eq(["Updated", "Updated"])
          user.posts.map(&.title).should eq(["Updated", "Updated"])
          user.cache.not_nil!.active?("categories").should be_true
        end
      end

      it "refreshes both parents after a bulk reassignment with returning" do
        temporary do
          reinit
          users = User.query.order_by(:id).with_posts.to_a
          posts = users.first.posts
          rows = posts.update_all({user_id: 102}, returning: {id: Int64})
          rows.sort.should eq([{301_i64}, {304_i64}])
          posts.to_a.should be_empty
          users.first.posts.to_a.should be_empty
          users.last.posts.count.should eq(4)
        end
      end

      it "invalidates shared through associations only after a successful update" do
        temporary do
          reinit
          users = User.query.order_by(:id).with_categories.to_a
          categories = users.first.categories
          fields = {"name" => "Updated"} of String => Lustra::SQL::Any
          expect_raises(Lustra::SQL::QueryBuildingError) { categories.update_all(fields) }
          users.first.cache.not_nil!.active?("categories").should be_true

          rows = categories.clear_distinct.update_all(fields, returning: {id: Int64})
          rows.sort.should eq([{201_i64}, {202_i64}])
          categories.map(&.name).should eq(["Updated", "Updated"])
          users.each do |user|
            user.categories.map(&.name).should eq(["Updated", "Updated"])
          end
        end
      end

      it "refreshes the parent after a bulk update on a filtered duplicate" do
        temporary do
          reinit
          user = User.query.where(id: 101).with_posts.first!
          posts = user.posts.dup.where(id: 301)
          posts.update_all({"title" => "Updated"} of String => Lustra::SQL::Any).should eq(1)
          user.posts.map(&.title).sort!.should eq(["Updated", "post 304"])
        end
      end

      it "refreshes eager-loaded associations when the same query is executed again" do
        temporary do
          reinit_example_models
          user = User.create!(first_name: "User")
          query = User.query.where(id: user.id).with_posts

          first_user = query.to_a.first
          first_user.posts.to_a.should be_empty

          post = Post.create!(user_id: user.id, title: "New post")

          User.query.where(id: user.id).with_posts.to_a.first.posts.map(&.id).should eq([post.id])
          query.to_a.first.posts.map(&.id).should eq([post.id])
          first_user.posts.to_a.should be_empty

          post.delete

          query.to_a.first.posts.to_a.should be_empty
        end
      end

      it "eager loads associations for each filtered duplicate" do
        temporary do
          reinit
          base = User.query.with_posts
          first = base.dup.where(id: 101).to_a
          second = base.dup.where(id: 102).to_a

          first.map(&.id).should eq([101])
          second.map(&.id).should eq([102])
          first.first.cache.not_nil!.hit("posts", 102_i64, Post).should be_empty
          second.first.cache.not_nil!.hit("posts", 101_i64, Post).should be_empty
          Lustra::Model::QueryCache.reset_counter

          first.first.posts.map(&.id).sort!.should eq([301, 304])
          second.first.posts.map(&.id).sort!.should eq([302, 303])
          Lustra::Model::QueryCache.cache_hitted.should eq(2)
        end
      end

      it "preserves belongs_to, has_one, and through eager loading on duplicates" do
        temporary do
          reinit
          UserInfo.create!(user_id: 101, registration_number: 123)

          post = Post.query.with_user.dup.where(id: 301).to_a.first
          user = User.query.with_info.dup.where(id: 101).to_a.first
          category = Category.query.with_users.dup.where(id: 201).to_a.first
          Lustra::Model::QueryCache.reset_counter

          post.user.id.should eq(101)
          user.info!.registration_number.should eq(123)
          category.users.map(&.id).sort!.should eq([101, 102])
          Lustra::Model::QueryCache.cache_hitted.should eq(3)
        end
      end

      it "preserves polymorphic belongs_to eager loading on duplicates" do
        temporary do
          reinit_example_models
          employee = Employee.create!(id: 101, name: "Employee")
          product = Product.create!(id: 101, name: "Product")
          Picture.create!(name: "employee", imageable_id: employee.id, imageable_type: "Employee")
          Picture.create!(name: "product", imageable_id: product.id, imageable_type: "Product")

          pictures = Picture.query.with_imageable.dup.order_by(:name).to_a
          Lustra::Model::QueryCache.reset_counter

          pictures.first.imageable.as(Employee).id.should eq(employee.id)
          pictures.last.imageable.as(Product).id.should eq(product.id)
          Lustra::Model::QueryCache.cache_hitted.should eq(2)
        end
      end

      it "manage has_many relations" do
        temporary do
          reinit
          Lustra::Model::QueryCache.reset_counter
          # relations has_many
          User.query.first!.posts.count.should eq(2)
          User.query.with_posts(&.published.with_category).each do |user|
            Lustra::Model::QueryCache.reset_counter
            user.posts.count.should eq(2)
            Lustra::Model::QueryCache.cache_hitted.should eq(1)
          end
        end
      end

      it "be chained" do
        temporary do
          reinit
          Lustra::Model::QueryCache.reset_counter
          User.query.with_posts(&.with_category).each do |user|
            user.posts.each do |p|
              case p.id
              when 301, 302
                p.category.id.should eq 201
              when 303, 304
                p.category.id.should eq 202
              end
            end
          end
        end
      end

      it "be called in chain on the through relations" do
        temporary do
          reinit
          # Relation belongs_to
          Lustra::Model::QueryCache.reset_counter
          Post.query.with_user.each do |post|
            post.user.should_not be_nil
          end
          Lustra::Model::QueryCache.cache_hitted.should eq(4) # Number of posts

          Category.query.with_users(&.order_by("users.id", :asc)).order_by("id", :asc).each do |c|
            c.id.should_not be_nil
            c.users.each do |user|
              user.id.should_not be_nil
            end
          end
        end
      end

      it "manage polymorphic belongs_to relations" do
        temporary do
          reinit_example_models

          employee = Employee.create!(id: 101, name: "Employee")
          product = Product.create!(id: 101, name: "Product")

          Picture.create!(
            name: "employee picture",
            imageable_id: employee.id,
            imageable_type: "Employee"
          )
          Picture.create!(
            name: "product picture",
            imageable_id: product.id,
            imageable_type: "Product"
          )

          Lustra::Model::QueryCache.reset_counter

          Picture.query.with_imageable.order_by(:name).each do |picture|
            case picture.imageable_type
            when "Employee"
              picture.imageable.as(Employee).id.should eq(employee.id)
            when "Product"
              picture.imageable.as(Product).id.should eq(product.id)
            end
          end

          Lustra::Model::QueryCache.cache_hitted.should eq(2)
        end
      end
    end
  end
end
