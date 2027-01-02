require "sql-parser"
require "../expr/plan_builder"
require "../expr/udf"
require "../expr/window_expr"
require "../physical_plan/sort"

module QueryFlow
  # SQL-to-relational planning layer translating `SqlParser` AST nodes into
  # `QueryFlow::LogicalPlan` trees.
  #
  # ```
  # session = QueryFlow::Session.new
  # stmt = SqlParser::Parser.parse("SELECT 1 + 2 AS total")
  # plan = QueryFlow::SQL::SqlToRel.new(session).plan_statement(stmt)
  # ```
  module SQL
    # Translates a parsed `SqlParser::Statement` into a `QueryFlow::LogicalPlan`
    # using the active `Session`'s catalogs, schemas, and UDF registry.
    #
    # ```
    # session = QueryFlow::Session.new
    # stmt = SqlParser::Parser.parse("SELECT 1 + 2 AS total")
    # plan = QueryFlow::SQL::SqlToRel.new(session).plan_statement(stmt)
    # plan.schema[0].name # => "total"
    # ```
    class SqlToRel
      # Source span alias from `SqlParser`.
      private alias Span = SqlParser::Span
      # Parse error exception alias from `SqlParser`.
      private alias ParseError = SqlParser::ParseError
      # Base SQL expression AST node alias from `SqlParser`.
      private alias SqlExpr = SqlParser::SqlExpr
      # Identifier AST node alias from `SqlParser`.
      private alias SqlIdent = SqlParser::SqlIdent
      # Literal value AST node alias from `SqlParser`.
      private alias SqlLiteral = SqlParser::SqlLiteral
      # Interval literal AST node alias from `SqlParser`.
      private alias SqlInterval = SqlParser::SqlInterval
      # Extended binary operator enum alias from `SqlParser`.
      private alias SqlExtendedOp = SqlParser::SqlExtendedOp
      # Extended binary expression AST node alias from `SqlParser`.
      private alias SqlExtendedBinary = SqlParser::SqlExtendedBinary
      # `IS [NOT] TRUE/FALSE/UNKNOWN` expression AST node alias from `SqlParser`.
      private alias SqlIsBool = SqlParser::SqlIsBool
      # Array literal expression AST node alias from `SqlParser`.
      private alias SqlArrayLiteral = SqlParser::SqlArrayLiteral
      # Array/list subscript expression AST node alias from `SqlParser`.
      private alias SqlSubscript = SqlParser::SqlSubscript
      # Grouping sets kind (`GROUPING SETS`, `ROLLUP`, `CUBE`) alias from `SqlParser`.
      private alias SqlGroupingSetsKind = SqlParser::SqlGroupingSetsKind
      # Grouping sets AST node alias from `SqlParser`.
      private alias SqlGroupingSets = SqlParser::SqlGroupingSets
      # Unary operator enum alias from `SqlParser`.
      private alias SqlUnaryOp = SqlParser::SqlUnaryOp
      # Unary expression AST node alias from `SqlParser`.
      private alias SqlUnary = SqlParser::SqlUnary
      # Binary expression AST node alias from `SqlParser`.
      private alias SqlBinary = SqlParser::SqlBinary
      # `IS [NOT] NULL` expression AST node alias from `SqlParser`.
      private alias SqlIsNull = SqlParser::SqlIsNull
      # `[NOT] BETWEEN` expression AST node alias from `SqlParser`.
      private alias SqlBetween = SqlParser::SqlBetween
      # `[NOT] LIKE/ILIKE` expression AST node alias from `SqlParser`.
      private alias SqlLike = SqlParser::SqlLike
      # `[NOT] IN (list)` expression AST node alias from `SqlParser`.
      private alias SqlInList = SqlParser::SqlInList
      # `[NOT] IN (subquery)` expression AST node alias from `SqlParser`.
      private alias SqlInSubquery = SqlParser::SqlInSubquery
      # `[NOT] EXISTS (subquery)` expression AST node alias from `SqlParser`.
      private alias SqlExists = SqlParser::SqlExists
      # Scalar subquery expression AST node alias from `SqlParser`.
      private alias SqlSubquery = SqlParser::SqlSubquery
      # `CAST` expression AST node alias from `SqlParser`.
      private alias SqlCast = SqlParser::SqlCast
      # `CASE WHEN ... END` expression AST node alias from `SqlParser`.
      private alias SqlCase = SqlParser::SqlCase
      # Window frame units (`ROWS`, `RANGE`, `GROUPS`) alias from `SqlParser`.
      private alias WindowFrameUnits = SqlParser::WindowFrameUnits
      # Window frame bound kind alias from `SqlParser`.
      private alias WindowFrameBoundKind = SqlParser::WindowFrameBoundKind
      # Window frame bound AST node alias from `SqlParser`.
      private alias WindowFrameBound = SqlParser::WindowFrameBound
      # Window frame specification AST node alias from `SqlParser`.
      private alias SqlWindowFrame = SqlParser::SqlWindowFrame
      # `OVER (...)` window specification AST node alias from `SqlParser`.
      private alias SqlWindowSpec = SqlParser::SqlWindowSpec
      # Function call AST node alias from `SqlParser`.
      private alias SqlFunction = SqlParser::SqlFunction
      # `SELECT` projection item base AST node alias from `SqlParser`.
      private alias SelectItem = SqlParser::SelectItem
      # Wildcard (`*` or `alias.*`) `SELECT` item AST node alias from `SqlParser`.
      private alias WildcardItem = SqlParser::WildcardItem
      # Expression `SELECT` item AST node alias from `SqlParser`.
      private alias ExprItem = SqlParser::ExprItem
      # `FROM` table factor base AST node alias from `SqlParser`.
      private alias TableFactor = SqlParser::TableFactor
      # Named table or CTE reference AST node alias from `SqlParser`.
      private alias NamedTable = SqlParser::NamedTable
      # Streaming window TVF kind (`TUMBLE`, `HOP`) alias from `SqlParser`.
      private alias WindowTvfKind = SqlParser::WindowTvfKind
      # Streaming window TVF AST node alias from `SqlParser`.
      private alias WindowTvf = SqlParser::WindowTvf
      # Derived subquery table factor AST node alias from `SqlParser`.
      private alias SubqueryTable = SqlParser::SubqueryTable
      # Inline `VALUES` table factor AST node alias from `SqlParser`.
      private alias ValuesTable = SqlParser::ValuesTable
      # Table-valued function (`UDTF`) factor AST node alias from `SqlParser`.
      private alias TableFunctionFactor = SqlParser::TableFunctionFactor
      # `UNNEST(...)` table factor AST node alias from `SqlParser`.
      private alias UnnestTable = SqlParser::UnnestTable
      # `JOIN` clause AST node alias from `SqlParser`.
      private alias JoinClause = SqlParser::JoinClause
      # `ORDER BY` item AST node alias from `SqlParser`.
      private alias OrderByItem = SqlParser::OrderByItem
      # Common table expression (`WITH`) AST node alias from `SqlParser`.
      private alias Cte = SqlParser::Cte
      # Set operation kind (`UNION`, `INTERSECT`, `EXCEPT`) alias from `SqlParser`.
      private alias SetOpKind = SqlParser::SetOpKind
      # Set operation branch AST node alias from `SqlParser`.
      private alias SetOpBranch = SqlParser::SetOpBranch
      # `SELECT` block AST node alias from `SqlParser`.
      private alias Select = SqlParser::Select
      # Full query AST node alias from `SqlParser`.
      private alias Query = SqlParser::Query
      # Top-level SQL statement base AST node alias from `SqlParser`.
      private alias Statement = SqlParser::Statement
      # Query statement wrapper AST node alias from `SqlParser`.
      private alias QueryStatement = SqlParser::QueryStatement
      # `EXPLAIN` statement AST node alias from `SqlParser`.
      private alias ExplainStatement = SqlParser::ExplainStatement
      # Column definition AST node alias from `SqlParser`.
      private alias ColumnDef = SqlParser::ColumnDef
      # `CREATE [EXTERNAL] TABLE` statement AST node alias from `SqlParser`.
      private alias CreateTableStatement = SqlParser::CreateTableStatement
      # `CREATE [OR REPLACE] VIEW` statement AST node alias from `SqlParser`.
      private alias CreateViewStatement = SqlParser::CreateViewStatement
      # `DROP TABLE` statement AST node alias from `SqlParser`.
      private alias DropTableStatement = SqlParser::DropTableStatement
      # `DROP VIEW` statement AST node alias from `SqlParser`.
      private alias DropViewStatement = SqlParser::DropViewStatement
      # `INSERT` statement AST node alias from `SqlParser`.
      private alias InsertStatement = SqlParser::InsertStatement
      # `DELETE` statement AST node alias from `SqlParser`.
      private alias DeleteStatement = SqlParser::DeleteStatement
      # `COPY` statement AST node alias from `SqlParser`.
      private alias CopyStatement = SqlParser::CopyStatement
      # `SHOW` statement kind enum alias from `SqlParser`.
      private alias ShowKind = SqlParser::ShowKind
      # `SHOW` statement AST node alias from `SqlParser`.
      private alias ShowStatement = SqlParser::ShowStatement
      # `DESCRIBE` statement AST node alias from `SqlParser`.
      private alias DescribeStatement = SqlParser::DescribeStatement
      # `SET` statement AST node alias from `SqlParser`.
      private alias SetStatement = SqlParser::SetStatement

      # Tracks table aliases -> available column names & remapping after joins.
      private class RelationScope
        # Maps alias (e.g. "o") -> Hash(original_col_name -> resolved_col_name_in_plan_schema)
        getter aliases = {} of String => Hash(String, String)

        # Unqualified names that must resolve to a specific plan column, taking
        # precedence over columns of the same name in the plan schema.
        getter columns = {} of String => String

        # Registers `alias_name` in this scope, mapping each field in `schema`
        # to its resolved column name (optionally overridden by `name_map`).
        def register(alias_name : String, schema : Arrow::Schema, name_map : Hash(String, String)? = nil) : Nil
          map = {} of String => String
          schema.fields.each do |f|
            map[f.name] = name_map ? (name_map[f.name]? || f.name) : f.name
          end
          @aliases[alias_name] = map
        end

        # Merges `left_scope` and `right_scope` into this scope, remapping right-side
        # column names to the disambiguated output names produced by `join_plan`.
        def merge_join(left_scope : RelationScope, right_scope : RelationScope, join_plan : Plan::Join) : Nil
          left_scope.aliases.each { |k, v| @aliases[k] = v.dup }
          right_fields = join_plan.right.schema.fields
          right_remap = {} of String => String
          right_fields.each_with_index do |rf, idx|
            unless join_plan.join_type.left_semi? || join_plan.join_type.left_anti?
              right_remap[rf.name] = join_plan.right_output_names[idx]
            end
          end

          right_scope.aliases.each do |k, v|
            mapped = {} of String => String
            v.each do |orig, cur|
              mapped[orig] = right_remap[cur]? || cur
            end
            @aliases[k] = mapped
          end
        end

        # Merges `left_scope` and `right_scope` into this scope, remapping right-side
        # column names to the disambiguated output names produced by `cross_plan`.
        def merge_cross_join(left_scope : RelationScope, right_scope : RelationScope, cross_plan : Plan::CrossJoin) : Nil
          left_scope.aliases.each { |k, v| @aliases[k] = v.dup }
          right_fields = cross_plan.right.schema.fields
          right_remap = {} of String => String
          right_fields.each_with_index do |rf, idx|
            right_remap[rf.name] = cross_plan.right_output_names[idx]
          end
          right_scope.aliases.each do |k, v|
            mapped = {} of String => String
            v.each do |orig, cur|
              mapped[orig] = right_remap[cur]? || cur
            end
            @aliases[k] = mapped
          end
        end

        # Resolves a table-qualified column reference `qualifier.col_name` to its
        # output column name in the current plan schema, raising `SchemaError` if unknown.
        def resolve_qualified(qualifier : String, col_name : String) : String
          table_map = @aliases[qualifier]? || raise SchemaError.new("Unknown table alias #{qualifier.inspect}")
          table_map[col_name]? || raise SchemaError.new("Column #{col_name.inspect} not found in #{qualifier.inspect}")
        end

        # Returns the resolved plan column names belonging to table alias `qualifier`,
        # used when expanding qualified wildcards (`alias.*`).
        def columns_for_alias(qualifier : String) : Array(String)
          table_map = @aliases[qualifier]? || raise SchemaError.new("Unknown table alias #{qualifier.inspect}")
          table_map.values
        end
      end

      # Names of the columns that replace scalar subqueries in rewritten expressions.
      private SCALAR_SUBQUERY_COLUMN = /\A__(corr_)?subq_val_/

      @@next_cte_id = Atomic(UInt64).new(1_u64)

      @session : Session
      @ctes = {} of String => LogicalPlan
      @subq_counter = 0

      # Creates a SQL planner bound to `session` for catalog, view, config, and
      # UDF/UDAF/UDWF/UDTF resolution.
      def initialize(@session : Session)
      end

      # Plans a top-level `SqlParser::Statement` (such as `SELECT`, `EXPLAIN`,
      # `CREATE TABLE/VIEW`, `DROP`, `INSERT`, `COPY`, `SHOW`, `DESCRIBE`, or
      # `SET`) into a `QueryFlow::LogicalPlan`.
      #
      # ```
      # session = QueryFlow::Session.new
      # stmt = SqlParser::Parser.parse("SELECT 42 AS answer")
      # plan = QueryFlow::SQL::SqlToRel.new(session).plan_statement(stmt)
      # ```
      def plan_statement(stmt : Statement) : LogicalPlan
        case stmt
        when QueryStatement
          plan_query(stmt.query)
        when ExplainStatement
          inner = plan_statement(stmt.statement)
          optimized = @session.optimize(inner)
          rows = [
            {"logical_plan", inner.explain.strip},
            {"optimized_logical_plan", optimized.explain.strip},
          ]
          if stmt.verbose? || stmt.analyze?
            phys = @session.create_physical_plan(optimized)
            rows << {"physical_plan", phys.explain.strip}
            if stmt.analyze?
              if analyzed = @session.run_explain_analyze(phys)
                rows << {"explain_analyze", analyzed}
              end
            end
          end
          Plan::ExplainPlan.new(rows)
        when CreateTableStatement
          plan_create_table(stmt)
        when CreateViewStatement
          plan_create_view(stmt)
        when DropTableStatement
          plan_drop_table(stmt)
        when DropViewStatement
          plan_drop_view(stmt)
        when InsertStatement
          plan_insert(stmt)
        when CopyStatement
          plan_copy(stmt)
        when ShowStatement
          plan_show(stmt)
        when DescribeStatement
          plan_describe(stmt)
        when SetStatement
          plan_set(stmt)
        else
          raise UnsupportedError.new("Unsupported SQL statement #{stmt.class}")
        end
      end

      # Normalizes an identifier according to the session's `enable_ident_normalization`
      # setting, downcasing unquoted names while preserving quoted ones.
      private def norm_name(name : String, quoted : Bool = false) : String
        (@session.config.enable_ident_normalization? && !quoted) ? name.downcase : name
      end

      # Converts a `SqlParser::TableReference` into a `QueryFlow::TableReference`.
      private def map_table_ref(ref : SqlParser::TableReference) : TableReference
        TableReference.new(ref.table, ref.schema, ref.catalog)
      end

      # Maps a `SqlParser::BinaryOp` to the corresponding logical `BinaryOp`.
      private def map_binary_op(op : SqlParser::BinaryOp) : BinaryOp
        case op
        when .add? then BinaryOp::Add
        when .sub? then BinaryOp::Sub
        when .mul? then BinaryOp::Mul
        when .div? then BinaryOp::Div
        when .eq?  then BinaryOp::Eq
        when .neq? then BinaryOp::Neq
        when .lt?  then BinaryOp::Lt
        when .lte? then BinaryOp::Lte
        when .gt?  then BinaryOp::Gt
        when .gte? then BinaryOp::Gte
        when .and? then BinaryOp::And
        when .or?  then BinaryOp::Or
        else
          raise UnsupportedError.new("Unsupported binary operator #{op}")
        end
      end

      # Maps a `SqlParser::JoinType` to the corresponding logical `JoinType`.
      private def map_join_type(jt : SqlParser::JoinType) : JoinType
        case jt
        when .inner?     then JoinType::Inner
        when .left?      then JoinType::Left
        when .right?     then JoinType::Right
        when .full?      then JoinType::Full
        when .left_semi? then JoinType::LeftSemi
        when .left_anti? then JoinType::LeftAnti
        else
          raise UnsupportedError.new("Unsupported join type #{jt}")
        end
      end

      # Maps an optional streaming `SqlParser::EmitMode` to a logical `EmitMode`.
      private def map_emit_mode(em : SqlParser::EmitMode?) : EmitMode?
        return nil unless em
        case em
        when .final?        then EmitMode::Final
        when .on_watermark? then EmitMode::OnWatermark
        when .changes?      then EmitMode::Changes
        else
          raise UnsupportedError.new("Unsupported emit mode #{em}")
        end
      end

      # Maps a `SqlParser::TimeUnit` to an `Arrow::TimeUnit`.
      private def map_time_unit(unit : SqlParser::TimeUnit) : Arrow::TimeUnit
        case unit
        when .second?      then Arrow::TimeUnit::Second
        when .millisecond? then Arrow::TimeUnit::Millisecond
        when .microsecond? then Arrow::TimeUnit::Microsecond
        when .nanosecond?  then Arrow::TimeUnit::Nanosecond
        else                    Arrow::TimeUnit::Nanosecond
        end
      end

      # Maps a parsed `SqlParser::DataType` to its corresponding `Arrow::DataType`.
      private def map_data_type(dt : SqlParser::DataType) : Arrow::DataType
        case dt.kind
        when .boolean?   then Arrow::DataType.boolean
        when .int8?      then Arrow::DataType.int8
        when .int16?     then Arrow::DataType.int16
        when .int32?     then Arrow::DataType.int32
        when .int64?     then Arrow::DataType.int64
        when .u_int8?    then Arrow::DataType.uint8
        when .u_int16?   then Arrow::DataType.uint16
        when .u_int32?   then Arrow::DataType.uint32
        when .u_int64?   then Arrow::DataType.uint64
        when .float32?   then Arrow::DataType.float32
        when .float64?   then Arrow::DataType.float64
        when .utf8?      then Arrow::DataType.utf8_view
        when .binary?    then Arrow::DataType.binary_view
        when .date?      then Arrow::DataType.date32
        when .timestamp? then Arrow::DataType.timestamp(map_time_unit(dt.time_unit || SqlParser::TimeUnit::Nanosecond), dt.timezone)
        when .interval?  then Arrow::DataType.interval(Arrow::IntervalUnit::MonthDayNano)
        when .decimal?   then Arrow::DataType.decimal128((dt.precision || 38_u8).to_i32, (dt.scale || 0_i8).to_i32)
        when .list?      then Arrow::DataType.list(map_data_type(dt.element_type.not_nil!))
        else
          raise UnsupportedError.new("Unsupported SQL data type #{dt}")
        end
      end

      # Converts a parsed `SqlInterval` into an `Arrow::IntervalMonthDayNano`.
      private def map_interval(iv : SqlInterval) : Arrow::IntervalMonthDayNano
        Arrow::IntervalMonthDayNano.new(iv.months, iv.days, iv.nanoseconds)
      end

      # Returns a normalized `TableReference`, lowercasing catalog/schema/table
      # names when identifier normalization is enabled.
      private def norm_ref(ref : SqlParser::TableReference) : TableReference
        return map_table_ref(ref) unless @session.config.enable_ident_normalization?
        TableReference.new(
          ref.table.downcase,
          ref.schema.try(&.downcase),
          ref.catalog.try(&.downcase),
        )
      end

      # Resolves `ref` against the session catalog, retrying with a normalized
      # reference when identifier normalization is enabled.
      private def resolve_table_with_norm(ref : SqlParser::TableReference) : TableProvider
        qref = map_table_ref(ref)
        if @session.config.enable_ident_normalization?
          begin
            return @session.resolve_table(qref)
          rescue SchemaError
            return @session.resolve_table(norm_ref(ref))
          end
        end
        @session.resolve_table(qref)
      end

      # Finds the actual field name in `schema` matching `name`, falling back to
      # case-insensitive matching for unquoted identifiers when normalization is enabled.
      private def lookup_schema_column(schema : Arrow::Schema, name : String, quoted : Bool = false) : String?
        return name if schema.index_of?(name)
        if @session.config.enable_ident_normalization? && !quoted
          dn = name.downcase
          schema.fields.each do |f|
            return f.name if f.name.downcase == dn
          end
        end
        nil
      end

      # Plans and executes a `CREATE [EXTERNAL] TABLE` (including CTAS) statement,
      # registering the resulting table provider in the active session.
      private def plan_create_table(stmt : CreateTableStatement) : LogicalPlan
        ref = stmt.name_quoted? ? map_table_ref(stmt.name) : norm_ref(stmt.name)
        if @session.table_exists?(ref)
          return Plan::EmptyRelation.new(Arrow::Schema.new([] of Arrow::Field)) if stmt.if_not_exists?
          raise SchemaError.new("Table #{ref} already exists")
        end

        if stmt.external? || stmt.location
          loc = stmt.location || raise ParseError.new("CREATE EXTERNAL TABLE requires LOCATION", Span.new(1, 1, 0))
          fmt = (stmt.stored_as || infer_format_from_uri(loc)).upcase
          handler = @session.external_format_handler?(fmt) ||
                    raise UnsupportedError.new("Unsupported external table format #{fmt.inspect}")
          explicit_schema = if stmt.columns.empty?
                              nil
                            else
                              Arrow::Schema.new(stmt.columns.map { |c| Arrow::Field.new(norm_name(c.name, c.quoted?), map_data_type(c.data_type), nullable: c.nullable?) })
                            end
          provider = handler.call(@session, ref.to_s, loc, explicit_schema, stmt.options)
          @session.register_table(ref.to_s, provider)
        elsif as_q = stmt.as_query
          q_plan = plan_query(as_q)
          unless stmt.columns.empty?
            col_names = stmt.columns.map { |c| norm_name(c.name, c.quoted?) }
            q_plan = apply_column_aliases(q_plan, col_names)
          end
          batches = @session.collect(q_plan)
          tbl = MemoryTable.new(q_plan.schema, batches)
          @session.register_table(ref.to_s, tbl)
        else
          fields = stmt.columns.map { |c| Arrow::Field.new(norm_name(c.name, c.quoted?), map_data_type(c.data_type), nullable: c.nullable?) }
          tbl = MemoryTable.new(Arrow::Schema.new(fields), [] of Arrow::RecordBatch)
          @session.register_table(ref.to_s, tbl)
        end
        Plan::EmptyRelation.new(Arrow::Schema.new([] of Arrow::Field))
      end

      # Plans and registers a `CREATE [OR REPLACE] VIEW` statement as a `ViewTable`
      # in the active session.
      private def plan_create_view(stmt : CreateViewStatement) : LogicalPlan
        ref = stmt.name_quoted? ? map_table_ref(stmt.name) : norm_ref(stmt.name)
        if @session.table_exists?(ref) && !stmt.or_replace?
          raise SchemaError.new("View #{ref} already exists")
        end
        col_aliases = stmt.columns.map { |c| norm_name(c) }
        view = ViewTable.new(@session, stmt.query, col_aliases)
        @session.register_table(ref.to_s, view)
        Plan::EmptyRelation.new(Arrow::Schema.new([] of Arrow::Field))
      end

      # Plans and executes a `DROP TABLE [IF EXISTS]` statement, deregistering the
      # table and releasing its memory.
      private def plan_drop_table(stmt : DropTableStatement) : LogicalPlan
        ref = stmt.name_quoted? ? map_table_ref(stmt.name) : norm_ref(stmt.name)
        unless @session.table_exists?(ref)
          return Plan::EmptyRelation.new(Arrow::Schema.new([] of Arrow::Field)) if stmt.if_exists?
          raise SchemaError.new("Table #{ref} does not exist")
        end
        @session.deregister_table(ref.to_s, release_memory: true)
        Plan::EmptyRelation.new(Arrow::Schema.new([] of Arrow::Field))
      end

      # Plans and executes a `DROP VIEW [IF EXISTS]` statement, deregistering the
      # view from the active session.
      private def plan_drop_view(stmt : DropViewStatement) : LogicalPlan
        ref = stmt.name_quoted? ? map_table_ref(stmt.name) : norm_ref(stmt.name)
        unless @session.table_exists?(ref)
          return Plan::EmptyRelation.new(Arrow::Schema.new([] of Arrow::Field)) if stmt.if_exists?
          raise SchemaError.new("View #{ref} does not exist")
        end
        @session.deregister_table(ref.to_s, release_memory: false)
        Plan::EmptyRelation.new(Arrow::Schema.new([] of Arrow::Field))
      end

      # Plans and executes an `INSERT INTO` statement from `VALUES` or a `SELECT`
      # query, aligning columns and casting types to the target table schema, and
      # returns a single-row plan containing the inserted row `count`.
      private def plan_insert(stmt : InsertStatement) : LogicalPlan
        provider = resolve_table_with_norm(stmt.table)
        target_schema = provider.schema

        source_plan : LogicalPlan = if q = stmt.query
          plan_query(q)
        elsif vals = stmt.values
          plan_values(vals)
        else
          raise ParseError.new("INSERT requires VALUES or SELECT query", Span.new(1, 1, 0))
        end

        src_schema = source_plan.schema
        proj_exprs = Array(LogicalExpr).new(target_schema.size)
        if stmt.columns.empty?
          unless src_schema.size == target_schema.size
            raise SchemaError.new("INSERT column count mismatch: expected #{target_schema.size}, got #{src_schema.size}")
          end
          target_schema.fields.each_with_index do |tf, i|
            sf = src_schema[i]
            e : LogicalExpr = ColumnExpr.new(sf.name)
            e = CastExpr.new(e, tf.data_type) if sf.data_type != tf.data_type
            proj_exprs << e.alias(tf.name)
          end
        else
          unless stmt.columns.size == src_schema.size
            raise SchemaError.new("INSERT column list has #{stmt.columns.size} names, source has #{src_schema.size} columns")
          end
          col_pos = {} of String => Int32
          stmt.columns.each_with_index do |cname, idx|
            resolved = lookup_schema_column(target_schema, cname) ||
                       raise SchemaError.new("Column #{cname.inspect} not found in target table #{stmt.table}")
            col_pos[resolved] = idx
          end
          target_schema.fields.each do |tf|
            if src_idx = col_pos[tf.name]?
              sf = src_schema[src_idx]
              e : LogicalExpr = ColumnExpr.new(sf.name)
              e = CastExpr.new(e, tf.data_type) if sf.data_type != tf.data_type
              proj_exprs << e.alias(tf.name)
            else
              proj_exprs << LiteralExpr.new(ScalarValue.null(tf.data_type)).alias(tf.name)
            end
          end
        end

        aligned = Plan::Projection.new(source_plan, proj_exprs)
        batches = @session.collect(aligned)
        inserted = begin
          provider.insert_batches(batches, @session.memory_pool)
        ensure
          batches.each(&.release)
        end

        count_schema = Arrow::Schema.new([Arrow::Field.new("count", Arrow::DataType.int64, nullable: false)])
        Plan::Values.new([[LiteralExpr.new(ScalarValue.from(inserted)).as(LogicalExpr)]], count_schema)
      end

      # Plans and executes a `COPY ... TO` statement exporting a query or table to
      # CSV, Arrow IPC, NDJSON, or a custom registered format, returning the written
      # row `count`.
      private def plan_copy(stmt : CopyStatement) : LogicalPlan
        source_plan : LogicalPlan = if q = stmt.source_query
          plan_query(q)
        elsif tref = stmt.source_table
          provider = resolve_table_with_norm(tref)
          Plan::TableScan.new(tref.to_s, provider)
        else
          raise ParseError.new("COPY requires a source query or table", Span.new(1, 1, 0))
        end

        fmt = (stmt.options["format"]? || infer_format_from_uri(stmt.location)).upcase
        written : Int64 = case fmt
        when "CSV"
          has_header = stmt.options["header"]?.try { |v| v.downcase != "false" }
          delim_str = stmt.options["delimiter"]?
          delim = delim_str && !delim_str.empty? ? delim_str[0] : ','
          csv_opts = IOFormat::CsvOptions.new(
            has_header: has_header.nil? ? true : has_header,
            delimiter: delim,
          )
          @session.write_csv(source_plan, stmt.location, csv_opts)
        when "IPC", "ARROW"
          @session.write_ipc(source_plan, stmt.location)
        when "NDJSON", "JSON", "JSONL"
          @session.write_ndjson(source_plan, stmt.location)
        else
          if writer = @session.copy_writer?(fmt)
            writer.call(@session, source_plan, stmt.location, stmt.options)
          else
            raise UnsupportedError.new("Unsupported COPY output format #{fmt.inspect}")
          end
        end

        count_schema = Arrow::Schema.new([Arrow::Field.new("count", Arrow::DataType.int64, nullable: false)])
        Plan::Values.new([[LiteralExpr.new(ScalarValue.from(written)).as(LogicalExpr)]], count_schema)
      end

      # Infers a storage format name (`PARQUET`, `VORTEX`, `IPC`, `NDJSON`, or
      # `CSV` by default) from the file extension of `uri`.
      private def infer_format_from_uri(uri : String) : String
        low = uri.downcase
        return "PARQUET" if low.ends_with?(".parquet") || low.ends_with?(".pq")
        return "VORTEX" if low.ends_with?(".vortex") || low.ends_with?(".vtx")
        return "IPC" if low.ends_with?(".ipc") || low.ends_with?(".arrow")
        return "NDJSON" if low.ends_with?(".ndjson") || low.ends_with?(".jsonl") || low.ends_with?(".json")
        "CSV"
      end

      # Plans a `SHOW` statement (`TABLES`, `COLUMNS`, `FUNCTIONS`, `ALL`, or a
      # single configuration setting) as an inline `Plan::Values` relation.
      private def plan_show(stmt : ShowStatement) : LogicalPlan
        case stmt.kind
        when .tables?
          schema = Arrow::Schema.new([
            Arrow::Field.new("table_catalog", Arrow::DataType.utf8_view, nullable: false),
            Arrow::Field.new("table_schema", Arrow::DataType.utf8_view, nullable: false),
            Arrow::Field.new("table_name", Arrow::DataType.utf8_view, nullable: false),
            Arrow::Field.new("table_type", Arrow::DataType.utf8_view, nullable: false),
          ])
          rows = [] of Array(LogicalExpr)
          @session.catalog_names.sort.each do |cat_name|
            cat = @session.catalog?(cat_name) || next
            cat.schema_names.sort.each do |sch_name|
              sch = cat.schema?(sch_name) || next
              sch.table_names.sort.each do |tname|
                prov = sch.table?(tname)
                ttype = prov.is_a?(ViewTable) ? "VIEW" : "BASE TABLE"
                rows << [
                  LiteralExpr.new(ScalarValue.from(cat_name)).as(LogicalExpr),
                  LiteralExpr.new(ScalarValue.from(sch_name)).as(LogicalExpr),
                  LiteralExpr.new(ScalarValue.from(tname)).as(LogicalExpr),
                  LiteralExpr.new(ScalarValue.from(ttype)).as(LogicalExpr),
                ]
              end
            end
          end
          Plan::Values.new(rows, schema)
        when .columns?
          plan_describe_schema(resolve_table_with_norm(stmt.target.not_nil!).schema)
        when .functions?
          schema = Arrow::Schema.new([
            Arrow::Field.new("name", Arrow::DataType.utf8_view, nullable: false),
            Arrow::Field.new("function_type", Arrow::DataType.utf8_view, nullable: false),
          ])
          rows = [] of Array(LogicalExpr)
          %w[count sum avg min max first last any_value bool_and bool_or bit_and bit_or bit_xor
            corr covar_pop covar_samp median percentile_cont percentile_disc approx_percentile
            approx_count_distinct stddev stddev_pop stddev_samp variance var_pop var_samp
            string_agg array_agg].each do |fn|
            rows << [LiteralExpr.new(ScalarValue.from(fn)).as(LogicalExpr), LiteralExpr.new(ScalarValue.from("AGGREGATE")).as(LogicalExpr)]
          end
          %w[row_number rank dense_rank ntile percent_rank cume_dist lag lead first_value last_value nth_value].each do |fn|
            rows << [LiteralExpr.new(ScalarValue.from(fn)).as(LogicalExpr), LiteralExpr.new(ScalarValue.from("WINDOW")).as(LogicalExpr)]
          end
          @session.udf_names.each do |fn|
            rows << [LiteralExpr.new(ScalarValue.from(fn)).as(LogicalExpr), LiteralExpr.new(ScalarValue.from("SCALAR")).as(LogicalExpr)]
          end
          @session.udaf_names.each do |fn|
            rows << [LiteralExpr.new(ScalarValue.from(fn)).as(LogicalExpr), LiteralExpr.new(ScalarValue.from("AGGREGATE")).as(LogicalExpr)]
          end
          @session.udwf_names.each do |fn|
            rows << [LiteralExpr.new(ScalarValue.from(fn)).as(LogicalExpr), LiteralExpr.new(ScalarValue.from("WINDOW")).as(LogicalExpr)]
          end
          @session.udtf_names.each do |fn|
            rows << [LiteralExpr.new(ScalarValue.from(fn)).as(LogicalExpr), LiteralExpr.new(ScalarValue.from("TABLE")).as(LogicalExpr)]
          end
          Plan::Values.new(rows, schema)
        when .all?
          schema = Arrow::Schema.new([
            Arrow::Field.new("name", Arrow::DataType.utf8_view, nullable: false),
            Arrow::Field.new("value", Arrow::DataType.utf8_view, nullable: false),
          ])
          rows = config_entries(@session.config).map do |k, v|
            [LiteralExpr.new(ScalarValue.from(k)).as(LogicalExpr), LiteralExpr.new(ScalarValue.from(v)).as(LogicalExpr)]
          end
          Plan::Values.new(rows, schema)
        when .setting?
          raw_key = stmt.setting_name.not_nil!.downcase
          key = raw_key.lchop("queryflow.")
          entries = config_entries(@session.config)
          val = entries[key]? || raise SchemaError.new("Unknown configuration setting #{raw_key.inspect}")
          schema = Arrow::Schema.new([
            Arrow::Field.new("name", Arrow::DataType.utf8_view, nullable: false),
            Arrow::Field.new("value", Arrow::DataType.utf8_view, nullable: false),
          ])
          Plan::Values.new([[LiteralExpr.new(ScalarValue.from(raw_key)).as(LogicalExpr), LiteralExpr.new(ScalarValue.from(val)).as(LogicalExpr)]], schema)
        else
          raise UnsupportedError.new("Unsupported SHOW kind #{stmt.kind}")
        end
      end

      # Formats the configurable fields of `cfg` into a name-to-value string map
      # for `SHOW ALL` and `SHOW <setting>`.
      private def config_entries(cfg : SessionConfig) : Hash(String, String)
        {
          "target_partitions"            => cfg.target_partitions.to_s,
          "batch_size"                   => cfg.batch_size.to_s,
          "max_groups"                   => (cfg.max_groups || "unlimited").to_s,
          "information_schema"           => cfg.information_schema?.to_s,
          "enable_ident_normalization"   => cfg.enable_ident_normalization?.to_s,
          "coalesce_batches"             => cfg.coalesce_batches?.to_s,
          "max_recursive_cte_iterations" => cfg.max_recursive_cte_iterations.to_s,
          "spill_memory_budget"          => (cfg.spill_memory_budget || "unlimited").to_s,
          "scan_bytes_limit"             => (cfg.scan_bytes_limit || "unlimited").to_s,
          "memory_limit_bytes"           => (cfg.memory_limit_bytes || "unlimited").to_s,
        }
      end

      # Plans a `DESCRIBE` statement for the target table or view.
      private def plan_describe(stmt : DescribeStatement) : LogicalPlan
        plan_describe_schema(resolve_table_with_norm(stmt.target).schema)
      end

      # Builds a `Plan::Values` relation describing the `column_name`, `data_type`,
      # and `is_nullable` attributes of each field in `sch`.
      private def plan_describe_schema(sch : Arrow::Schema) : LogicalPlan
        out_schema = Arrow::Schema.new([
          Arrow::Field.new("column_name", Arrow::DataType.utf8_view, nullable: false),
          Arrow::Field.new("data_type", Arrow::DataType.utf8_view, nullable: false),
          Arrow::Field.new("is_nullable", Arrow::DataType.utf8_view, nullable: false),
        ])
        rows = sch.fields.map do |f|
          [
            LiteralExpr.new(ScalarValue.from(f.name)).as(LogicalExpr),
            LiteralExpr.new(ScalarValue.from(f.data_type.to_s)).as(LogicalExpr),
            LiteralExpr.new(ScalarValue.from(f.nullable? ? "YES" : "NO")).as(LogicalExpr),
          ]
        end
        Plan::Values.new(rows, out_schema)
      end

      # Parses a boolean configuration value string (`true`/`false`, `1`/`0`,
      # `yes`/`no`, `on`/`off`), raising `ArgumentError` on unrecognized input.
      private def parse_bool_setting(v : String) : Bool
        case v.downcase
        when "true", "1", "yes", "on"  then true
        when "false", "0", "no", "off" then false
        else                                raise ArgumentError.new("Invalid boolean setting value #{v.inspect}")
        end
      end

      # Plans and applies a `SET` statement to update the active `SessionConfig`.
      private def plan_set(stmt : SetStatement) : LogicalPlan
        cfg = @session.config
        key = stmt.name.downcase.lchop("queryflow.")
        val = stmt.value
        target_partitions = cfg.target_partitions
        batch_size = cfg.batch_size
        max_groups = cfg.max_groups
        query_timeout = cfg.query_timeout
        spill_budget = cfg.spill_memory_budget
        scan_limit = cfg.scan_bytes_limit
        mem_limit = cfg.memory_limit_bytes
        info_schema = cfg.information_schema?
        ident_norm = cfg.enable_ident_normalization?
        coalesce = cfg.coalesce_batches?
        max_rec = cfg.max_recursive_cte_iterations

        case key
        when "target_partitions"            then target_partitions = val.to_i32
        when "batch_size"                   then batch_size = val.to_i32
        when "max_groups"                   then max_groups = val.downcase == "unlimited" ? nil : val.to_i64
        when "spill_memory_budget"          then spill_budget = val.downcase == "unlimited" ? nil : val.to_i64
        when "scan_bytes_limit"             then scan_limit = val.downcase == "unlimited" ? nil : val.to_i64
        when "memory_limit_bytes"           then mem_limit = val.downcase == "unlimited" ? nil : val.to_i64
        when "information_schema"           then info_schema = parse_bool_setting(val)
        when "enable_ident_normalization"   then ident_norm = parse_bool_setting(val)
        when "coalesce_batches"             then coalesce = parse_bool_setting(val)
        when "max_recursive_cte_iterations" then max_rec = val.to_i32
        else
          raise SchemaError.new("Unknown configuration setting #{stmt.name.inspect}")
        end

        @session.config = SessionConfig.new(
          target_partitions: target_partitions,
          batch_size: batch_size,
          max_groups: max_groups,
          query_timeout: query_timeout,
          spill_memory_budget: spill_budget,
          scan_bytes_limit: scan_limit,
          memory_limit_bytes: mem_limit,
          information_schema: info_schema,
          enable_ident_normalization: ident_norm,
          coalesce_batches: coalesce,
          max_recursive_cte_iterations: max_rec,
        )
        Plan::EmptyRelation.new(Arrow::Schema.new([] of Arrow::Field))
      end

      # Wraps `plan` in a `Plan::Projection` that renames its output columns to
      # `aliases` when non-empty, raising `SchemaError` if the widths differ.
      private def apply_column_aliases(plan : LogicalPlan, aliases : Array(String)) : LogicalPlan
        return plan if aliases.empty?
        unless aliases.size == plan.schema.size
          raise SchemaError.new("Column alias count (#{aliases.size}) does not match relation width (#{plan.schema.size})")
        end
        exprs = plan.schema.fields.each_with_index.map do |f, i|
          ColumnExpr.new(f.name).alias(aliases[i]).as(LogicalExpr)
        end.to_a
        Plan::Projection.new(plan, exprs)
      end

      # Plans a `VALUES` clause into a `Plan::Values` node with optional `column_aliases`.
      private def plan_values(rows : Array(Array(SqlExpr)), column_aliases : Array(String) = [] of String) : Plan::Values
        empty_schema = Arrow::Schema.new([] of Arrow::Field)
        empty_scope = RelationScope.new
        planned_rows = rows.map do |row|
          row.map { |e| plan_expr(e, empty_schema, empty_scope) }
        end
        Plan::Values.from_rows(planned_rows, column_aliases)
      end

      # Plans a `SqlParser::Query` (including `WITH` / `WITH RECURSIVE` CTEs,
      # `VALUES`, set operations, `SELECT`, `ORDER BY`, `LIMIT`, and `OFFSET`)
      # into a `QueryFlow::LogicalPlan`.
      #
      # ```
      # session = QueryFlow::Session.new
      # stmt = SqlParser::Parser.parse("SELECT 1 AS n").as(SqlParser::QueryStatement)
      # plan = QueryFlow::SQL::SqlToRel.new(session).plan_query(stmt.query)
      # ```
      def plan_query(query : Query) : LogicalPlan
        saved_ctes = @ctes.dup
        begin
          unless query.ctes.empty?
            cte_refs = count_cte_references(query)
            query.ctes.each do |cte|
              cte_name = norm_name(cte.name)
              planned : LogicalPlan = if query.recursive? && is_recursive_cte?(cte)
                plan_recursive_cte(cte, cte_name)
              else
                p = plan_query(cte.query)
                apply_column_aliases(p, cte.columns.map { |c| norm_name(c) })
              end
              refs = cte_refs[cte.name]? || cte_refs[cte_name]? || 0
              if refs >= 2
                cid = @@next_cte_id.add(1_u64)
                @ctes[cte_name] = Plan::SharedCte.new(cte_name, planned, cid, refs)
              else
                @ctes[cte_name] = planned
              end
            end
          end

          if vals = query.values
            base : LogicalPlan = plan_values(vals)
            unless query.set_ops.empty?
              acc = base
              query.set_ops.each do |br|
                rhs = plan_query(br.right)
                acc = Plan::SetOp.new(acc, rhs, br.kind, all: br.all?)
              end
              base = acc
            end
            return apply_order_and_limit(base, query, nil, RelationScope.new, is_aggregate: true)
          end

          unless query.set_ops.empty?
            plan = plan_set_op_query(query)
            return apply_order_and_limit(plan, query, nil, RelationScope.new, is_aggregate: true)
          end

          if lq = query.left_query
            plan = plan_query(lq)
            return apply_order_and_limit(plan, query, nil, RelationScope.new, is_aggregate: true)
          end

          plan_select_with_modifiers(query)
        ensure
          @ctes = saved_ctes
        end
      end

      # Returns `true` when `cte` is a single `UNION [ALL]` whose right branch
      # references the CTE's own name.
      private def is_recursive_cte?(cte : Cte) : Bool
        q = cte.query
        return false unless q.set_ops.size == 1 && q.set_ops[0].kind.union?
        counts = Hash(String, Int32).new(0)
        names = Set{cte.name, norm_name(cte.name)}
        count_refs_in_query(q.set_ops[0].right, names, counts)
        counts.values.sum > 0
      end

      # Plans a recursive CTE into a `Plan::RecursiveCte` with an anchor branch,
      # a working table scan for self-references, and a recursive step branch.
      private def plan_recursive_cte(cte : Cte, cte_name : String) : LogicalPlan
        q = cte.query
        anchor_query = Query.new(q.select, left_query: q.left_query, values: q.values)
        anchor = plan_query(anchor_query)
        col_aliases = cte.columns.map { |c| norm_name(c) }
        anchor = apply_column_aliases(anchor, col_aliases) unless col_aliases.empty?

        working = WorkingTableProvider.new(anchor.schema)
        saved_self = @ctes[cte_name]?
        @ctes[cte_name] = Plan::TableScan.new(cte_name, working)
        begin
          rec_branch = q.set_ops[0]
          rec_plan = plan_query(rec_branch.right)
          unless col_aliases.empty?
            rec_plan = apply_column_aliases(rec_plan, col_aliases)
          end
          Plan::RecursiveCte.new(
            cte_name,
            anchor,
            rec_plan,
            working,
            distinct: !rec_branch.all?,
            max_iterations: @session.config.max_recursive_cte_iterations,
          )
        ensure
          if saved_self
            @ctes[cte_name] = saved_self
          else
            @ctes.delete(cte_name)
          end
        end
      end

      # Counts how many times each CTE defined in `query` is referenced across
      # later CTEs, the main query body, and any set operation branches so
      # multi-referenced CTEs can be wrapped in `Plan::SharedCte`.
      private def count_cte_references(query : Query) : Hash(String, Int32)
        counts = Hash(String, Int32).new(0)
        cte_names = query.ctes.map(&.name).to_set
        query.ctes.each_with_index do |cte, i|
          # Only earlier CTEs can be referenced by later CTEs
          earlier = query.ctes[0...i].map(&.name).to_set
          count_refs_in_query(cte.query, earlier, counts) unless earlier.empty?
        end
        if lq = query.left_query
          count_refs_in_query(lq, cte_names, counts)
        else
          count_refs_in_select(query.select, cte_names, counts)
        end
        query.set_ops.each do |br|
          count_refs_in_query(br.right, cte_names, counts)
        end
        counts
      end

      # Recursively counts references to unshadowed CTE `names` inside `q`.
      private def count_refs_in_query(q : Query, names : Set(String), counts : Hash(String, Int32)) : Nil
        shadowed = names - q.ctes.map(&.name).to_set
        q.ctes.each { |c| count_refs_in_query(c.query, shadowed, counts) }
        if lq = q.left_query
          count_refs_in_query(lq, shadowed, counts)
        else
          count_refs_in_select(q.select, shadowed, counts)
        end
        q.set_ops.each { |br| count_refs_in_query(br.right, shadowed, counts) }
      end

      # Counts references to CTE `names` across all clauses (`FROM`, `JOIN`,
      # `WHERE`, `SELECT`, `HAVING`) of `sel`.
      private def count_refs_in_select(sel : Select, names : Set(String), counts : Hash(String, Int32)) : Nil
        if f = sel.from
          count_refs_in_factor(f, names, counts)
        end
        sel.joins.each do |jc|
          count_refs_in_factor(jc.relation, names, counts)
          if c = jc.condition
            count_refs_in_expr(c, names, counts)
          end
        end
        if w = sel.selection
          count_refs_in_expr(w, names, counts)
        end
        sel.projection.each do |item|
          count_refs_in_expr(item.expr, names, counts) if item.is_a?(ExprItem)
        end
        if h = sel.having
          count_refs_in_expr(h, names, counts)
        end
      end

      # Counts references to CTE `names` within a `FROM` or `JOIN` table `factor`.
      private def count_refs_in_factor(factor : TableFactor, names : Set(String), counts : Hash(String, Int32)) : Nil
        case factor
        when NamedTable
          if factor.reference.catalog.nil? && factor.reference.schema.nil? && names.includes?(factor.reference.table)
            counts[factor.reference.table] += 1
          end
        when SubqueryTable
          count_refs_in_query(factor.query, names, counts)
        when WindowTvf
          count_refs_in_factor(factor.table, names, counts)
        end
      end

      # Recursively counts references to CTE `names` inside subqueries nested
      # within `expr`.
      private def count_refs_in_expr(expr : SqlExpr, names : Set(String), counts : Hash(String, Int32)) : Nil
        case expr
        when SqlSubquery
          count_refs_in_query(expr.query, names, counts)
        when SqlExists
          count_refs_in_query(expr.subquery, names, counts)
        when SqlInSubquery
          count_refs_in_expr(expr.expr, names, counts)
          count_refs_in_query(expr.subquery, names, counts)
        when SqlInList
          count_refs_in_expr(expr.expr, names, counts)
          expr.list.each { |e| count_refs_in_expr(e, names, counts) }
        when SqlBinary
          count_refs_in_expr(expr.left, names, counts)
          count_refs_in_expr(expr.right, names, counts)
        when SqlExtendedBinary
          count_refs_in_expr(expr.left, names, counts)
          count_refs_in_expr(expr.right, names, counts)
        when SqlUnary  then count_refs_in_expr(expr.expr, names, counts)
        when SqlCast   then count_refs_in_expr(expr.expr, names, counts)
        when SqlIsNull then count_refs_in_expr(expr.expr, names, counts)
        when SqlIsBool then count_refs_in_expr(expr.expr, names, counts)
        when SqlArrayLiteral
          expr.elements.each { |e| count_refs_in_expr(e, names, counts) }
        when SqlSubscript
          count_refs_in_expr(expr.expr, names, counts)
          count_refs_in_expr(expr.index, names, counts)
        when SqlLike
          count_refs_in_expr(expr.expr, names, counts)
          count_refs_in_expr(expr.pattern, names, counts)
        when SqlBetween
          count_refs_in_expr(expr.expr, names, counts)
          count_refs_in_expr(expr.low, names, counts)
          count_refs_in_expr(expr.high, names, counts)
        when SqlCase
          expr.branches.each do |c, v|
            count_refs_in_expr(c, names, counts)
            count_refs_in_expr(v, names, counts)
          end
          if e = expr.else_expr
            count_refs_in_expr(e, names, counts)
          end
        when SqlFunction
          expr.args.each { |a| count_refs_in_expr(a, names, counts) }
          if flt = expr.filter
            count_refs_in_expr(flt, names, counts)
          end
        end
      end

      # Plans a chain of `UNION`, `INTERSECT`, and `EXCEPT` branches respecting
      # standard SQL precedence (`INTERSECT` binds tighter than `UNION`/`EXCEPT`).
      private def plan_set_op_query(query : Query) : LogicalPlan
        # Respect SQL precedence: INTERSECT binds tighter than UNION / EXCEPT
        terms = [] of LogicalPlan
        ops = [] of {SetOpKind, Bool}

        first_plan = if lq = query.left_query
                       plan_query(lq)
                     else
                       plan_select_with_modifiers(Query.new(query.select, emit_mode: query.emit_mode))
                     end
        terms << first_plan

        query.set_ops.each do |br|
          rhs = plan_query(br.right)
          if br.kind.intersect?
            lhs = terms.pop
            terms << Plan::SetOp.new(lhs, rhs, SetOpKind::Intersect, all: br.all?)
          else
            ops << {br.kind, br.all?}
            terms << rhs
          end
        end

        acc = terms[0]
        ops.each_with_index do |(kind, all), i|
          acc = Plan::SetOp.new(acc, terms[i + 1], kind, all: all)
        end
        acc
      end

      # Plans the `FROM` clause of `sel` including all of its joins.
      private def plan_from(sel : Select) : {LogicalPlan, RelationScope, WindowSpec?}
        from_factor = sel.from
        unless from_factor
          one_row = Plan::EmptyRelation.new(Arrow::Schema.new([] of Arrow::Field), produce_one_row: true)
          return {one_row.as(LogicalPlan), RelationScope.new, nil.as(WindowSpec?)}
        end
        plan, scope, window_spec = plan_table_factor(from_factor)

        # Apply JOINs (including CROSS JOIN and CROSS JOIN UNNEST(...))
        sel.joins.each do |jc|
          if jc.cross?
            if (ut = jc.relation).is_a?(UnnestTable)
              plan, scope = plan_cross_unnest(plan, scope, ut)
            else
              right_plan, right_scope, right_win = plan_table_factor(jc.relation)
              raise UnsupportedError.new("Window TVF on right side of CROSS JOIN is not supported") if right_win
              cross_plan = Plan::CrossJoin.new(plan, right_plan)
              merged = RelationScope.new
              merged.merge_cross_join(scope, right_scope, cross_plan)
              plan = cross_plan
              scope = merged
            end
          else
            right_plan, right_scope, right_win = plan_table_factor(jc.relation)
            raise UnsupportedError.new("Window TVF on right side of JOIN is not supported") if right_win
            plan, scope = plan_join(plan, scope, right_plan, right_scope, jc)
          end
        end
        {plan, scope, window_spec}
      end

      # Plans a `SELECT` query end-to-end (`FROM`/`JOIN`, `WHERE` with subquery
      # decorrelation, scalar subqueries, `UNNEST`, aggregation or windowing,
      # `DISTINCT`, `ORDER BY`, and `LIMIT`/`OFFSET`).
      private def plan_select_with_modifiers(query : Query) : LogicalPlan
        sel = query.select
        plan, scope, window_spec = plan_from(sel)

        # Apply WHERE (including IN subquery, EXISTS subquery, and scalar subqueries)
        if where_expr = sel.selection
          plan = apply_where_with_subqueries(plan, scope, where_expr)
        end

        # Rewrite any scalar subqueries in SELECT projection into LEFT JOINed columns
        proj_items = sel.projection.map do |item|
          if item.is_a?(ExprItem) && contains_scalar_subquery?(item.expr)
            rewritten, new_plan = rewrite_scalar_subqueries(item.expr, plan, scope)
            plan = new_plan
            ExprItem.new(rewritten, item.alias_name).as(SelectItem)
          else
            item
          end
        end
        effective_sel = if proj_items == sel.projection
                          sel
                        else
                          Select.new(proj_items, sel.from, sel.joins, sel.selection, sel.group_by, sel.having, distinct: sel.distinct?)
                        end

        # Support `SELECT ..., UNNEST(col) [AS alias], ... FROM t`
        unnest_items = effective_sel.projection.select do |item|
          item.is_a?(ExprItem) && item.expr.is_a?(SqlFunction) && item.expr.as(SqlFunction).name.upcase == "UNNEST"
        end
        unless unnest_items.empty?
          rewritten_items = effective_sel.projection.map do |item|
            if item.is_a?(ExprItem) && item.expr.is_a?(SqlFunction) && item.expr.as(SqlFunction).name.upcase == "UNNEST"
              fn = item.expr.as(SqlFunction)
              raise ParseError.new("UNNEST expects 1 argument", Span.new(1, 1, 0)) unless fn.args.size == 1
              arg_expr = plan_expr(fn.args[0], plan.schema, scope)
              list_col_name = if arg_expr.is_a?(ColumnExpr)
                                arg_expr.name
                              else
                                tmp = "__unnest_src_#{@subq_counter += 1}"
                                keep_exprs = plan.schema.fields.map { |f| ColumnExpr.new(f.name).as(LogicalExpr) }
                                keep_exprs << arg_expr.alias(tmp)
                                plan = Plan::Projection.new(plan, keep_exprs)
                                tmp
                              end
              out_col = item.alias_name || list_col_name
              plan = Plan::Unnest.new(plan, list_col_name, out_col)
              ExprItem.new(SqlIdent.new([out_col]), item.alias_name).as(SelectItem)
            else
              item
            end
          end
          effective_sel = Select.new(rewritten_items, effective_sel.from, effective_sel.joins, effective_sel.selection, effective_sel.group_by, effective_sel.having, distinct: effective_sel.distinct?)
        end

        # Determine whether this query performs aggregation / windowing
        is_aggregate = !effective_sel.group_by.empty? || !window_spec.nil? || !effective_sel.having.nil? ||
                       effective_sel.projection.any? { |item| item.is_a?(ExprItem) && contains_aggregate?(item.expr) }

        pre_proj_plan = plan
        order_by = query.order_by
        visible_cols : Array(String)? = nil
        if is_aggregate
          emit_mode = map_emit_mode(query.emit_mode)
          plan = plan_aggregate_select(pre_proj_plan, scope, effective_sel, window_spec, emit_mode)
          unless effective_sel.distinct?
            order_by, hidden_items = extract_hidden_sort_items(order_by, plan.schema)
            unless hidden_items.empty?
              visible_cols = plan.schema.column_names
              items = effective_sel.projection + hidden_items
              sort_sel = Select.new(items, effective_sel.from, effective_sel.joins, effective_sel.selection, effective_sel.group_by, effective_sel.having)
              plan = plan_aggregate_select(pre_proj_plan, scope, sort_sel, window_spec, emit_mode)
            end
          end
        elsif effective_sel.projection.any? { |item| item.is_a?(ExprItem) && contains_window?(item.expr) }
          plan = plan_window_select(plan, scope, effective_sel)
        else
          proj_exprs = build_projection_list(effective_sel.projection, plan.schema, scope)
          plan = Plan::Projection.new(plan, proj_exprs)
        end

        if effective_sel.distinct?
          order_by = resolve_distinct_order_by(order_by, plan, pre_proj_plan.schema, scope) unless is_aggregate
          plan = Plan::Distinct.new(plan)
        end

        plan = apply_order_and_limit(plan, query, effective_sel.distinct? ? nil : pre_proj_plan, scope, is_aggregate: is_aggregate || effective_sel.distinct?, order_by: order_by)
        if visible = visible_cols
          plan = Plan::Projection.new(plan, visible.map { |c| ColumnExpr.new(c).as(LogicalExpr) })
        end
        plan
      end

      # Returns `true` when `expr` can be sorted on using only the query's output columns.
      private def sortable_by_output?(expr : SqlExpr, schema : Arrow::Schema) : Bool
        return true if resolve_ordinal_column(expr, schema)
        return false if contains_aggregate?(expr) || contains_window?(expr)
        plan_expr(expr, schema, RelationScope.new)
        true
      rescue SchemaError
        false
      end

      # Moves `ORDER BY` expressions of an aggregate query that its output columns
      # cannot answer (`ORDER BY t.key`, `ORDER BY COUNT(*)`, or a group key that
      # was not selected) into extra SELECT items to sort by and then discard.
      private def extract_hidden_sort_items(
        order_by : Array(OrderByItem),
        schema : Arrow::Schema,
      ) : {Array(OrderByItem), Array(SelectItem)}
        hidden = [] of SelectItem
        resolved = order_by.map do |ob|
          next ob if sortable_by_output?(ob.expr, schema)
          name = "__sort_#{@subq_counter += 1}"
          hidden << ExprItem.new(ob.expr, name)
          OrderByItem.new(SqlIdent.new([name], [true]), ob.asc?, ob.nulls_first?)
        end
        {resolved, hidden}
      end

      # Points `ORDER BY` expressions of a `SELECT DISTINCT` at the output column
      # computing the same value, so `SELECT DISTINCT t.a ... ORDER BY t.a` works.
      private def resolve_distinct_order_by(
        order_by : Array(OrderByItem),
        plan : LogicalPlan,
        input_schema : Arrow::Schema,
        scope : RelationScope,
      ) : Array(OrderByItem)
        return order_by unless plan.is_a?(Plan::Projection)
        order_by.map do |ob|
          next ob if sortable_by_output?(ob.expr, plan.schema)
          wanted = plan_expr(ob.expr, input_schema, scope).to_s
          idx = plan.exprs.index { |e| (e.is_a?(AliasExpr) ? e.expr : e).to_s == wanted }
          unless idx
            raise SchemaError.new("ORDER BY expressions must appear in the select list of SELECT DISTINCT, got #{wanted}")
          end
          OrderByItem.new(SqlIdent.new([plan.schema[idx].name], [true]), ob.asc?, ob.nulls_first?)
        end
      end

      # Applies `ORDER BY` (supporting 1-based positional ordinals and, for
      # non-aggregate projections, pre-projection columns) followed by `LIMIT`/`OFFSET`.
      private def apply_order_and_limit(
        plan : LogicalPlan,
        query : Query,
        pre_proj_plan : LogicalPlan?,
        scope : RelationScope,
        is_aggregate : Bool,
        order_by : Array(OrderByItem) = query.order_by,
      ) : LogicalPlan
        # Apply ORDER BY (resolving against output schema first, including 1-based positional ordinals;
        # for non-aggregate projections, also allow sorting by columns from the pre-projection FROM scope).
        unless order_by.empty?
          empty_scope = RelationScope.new
          if !is_aggregate && plan.is_a?(Plan::Projection) && pre_proj_plan
            proj_input = plan.input
            extra_exprs = [] of LogicalExpr
            extra_names = Set(String).new
            plan.schema.fields.each { |f| extra_names.add(f.name) }

            sort_exprs = order_by.map do |ob|
              if ord_col = resolve_ordinal_column(ob.expr, plan.schema)
                SortExpr.new(ord_col, asc: ob.asc?, nulls_first: ob.nulls_first?)
              else
                begin
                  e = plan_expr(ob.expr, plan.schema, empty_scope)
                  SortExpr.new(e, asc: ob.asc?, nulls_first: ob.nulls_first?)
                rescue SchemaError
                  e = plan_expr(ob.expr, proj_input.schema, scope)
                  e.referenced_columns.each do |col_name|
                    unless extra_names.includes?(col_name)
                      extra_names.add(col_name)
                      extra_exprs << ColumnExpr.new(col_name).as(LogicalExpr)
                    end
                  end
                  SortExpr.new(e, asc: ob.asc?, nulls_first: ob.nulls_first?)
                end
              end
            end

            if extra_exprs.empty?
              plan = Plan::Sort.new(plan, sort_exprs)
            else
              orig_fields = plan.schema.fields
              wide_exprs = plan.exprs.dup
              extra_exprs.each { |ee| wide_exprs << ee }
              wide_proj = Plan::Projection.new(proj_input, wide_exprs)
              sorted = Plan::Sort.new(wide_proj, sort_exprs)
              trim_exprs = Array(LogicalExpr).new(orig_fields.size)
              orig_fields.each { |f| trim_exprs << ColumnExpr.new(f.name).as(LogicalExpr) }
              plan = Plan::Projection.new(sorted, trim_exprs)
            end
          else
            sort_exprs = order_by.map do |ob|
              e = resolve_ordinal_column(ob.expr, plan.schema) || plan_expr(ob.expr, plan.schema, empty_scope)
              SortExpr.new(e, asc: ob.asc?, nulls_first: ob.nulls_first?)
            end
            plan = Plan::Sort.new(plan, sort_exprs)
          end
        end

        # Apply LIMIT / OFFSET
        if query.limit || query.offset
          plan = Plan::Limit.new(plan, skip: query.offset || 0_i64, fetch: query.limit)
        end

        plan
      end

      # Plans a `CROSS JOIN UNNEST(...)` table factor by projecting non-column
      # arguments into a temporary column, wrapping in `Plan::Unnest`, and
      # updating the active `RelationScope`.
      private def plan_cross_unnest(
        left : LogicalPlan,
        scope : RelationScope,
        ut : UnnestTable,
      ) : {LogicalPlan, RelationScope}
        arg_expr = plan_expr(ut.expr, left.schema, scope)
        plan = left
        list_col_name = if arg_expr.is_a?(ColumnExpr)
                          arg_expr.name
                        else
                          tmp = "__unnest_src_#{@subq_counter += 1}"
                          exprs = plan.schema.fields.map { |f| ColumnExpr.new(f.name).as(LogicalExpr) }
                          exprs << arg_expr.alias(tmp)
                          plan = Plan::Projection.new(plan, exprs)
                          tmp
                        end
        out_name = ut.alias_name || list_col_name
        unnested = Plan::Unnest.new(plan, list_col_name, out_name)
        new_scope = RelationScope.new
        scope.aliases.each do |al, map|
          updated = {} of String => String
          map.each { |k, v| updated[k] = (v == list_col_name ? out_name : v) }
          new_scope.aliases[al] = updated
        end
        if al = ut.alias_name
          new_scope.aliases[al] = {al => out_name, out_name => out_name}
        end
        {unnested, new_scope}
      end

      # Applies a `WHERE` predicate to `plan`, evaluating plain conjuncts first
      # and then lowering `IN`, `EXISTS`, and scalar subqueries into joins/filters.
      private def apply_where_with_subqueries(
        plan : LogicalPlan,
        scope : RelationScope,
        where_expr : SqlExpr,
      ) : LogicalPlan
        # Plain predicates go first so subqueries only see the rows that survive them.
        subquery_conjuncts, plain = split_sql_and(where_expr).partition { |conj| contains_subquery?(conj) }
        plan = filter_by(plan, plain.map { |conj| plan_expr(conj, plan.schema, scope) })

        scalar_preds = [] of LogicalExpr
        subquery_conjuncts.each do |conj|
          if conj.is_a?(SqlInSubquery)
            plan = apply_in_subquery(plan, scope, conj)
          elsif conj.is_a?(SqlExists)
            plan = apply_exists_subquery(plan, scope, conj.subquery, conj.negated?)
          elsif conj.is_a?(SqlUnary) && conj.op.not? && conj.expr.is_a?(SqlExists)
            ex = conj.expr.as(SqlExists)
            plan = apply_exists_subquery(plan, scope, ex.subquery, !ex.negated?)
          else
            if contains_scalar_subquery?(conj)
              conj, plan = rewrite_scalar_subqueries(conj, plan, scope)
            end
            scalar_preds << plan_expr(conj, plan.schema, scope)
          end
        end
        filter_by(plan, scalar_preds)
      end

      # Combines `predicates` with `AND` and wraps `plan` in a `Plan::Filter`
      # when non-empty, returning `plan` unchanged otherwise.
      private def filter_by(plan : LogicalPlan, predicates : Array(LogicalExpr)) : LogicalPlan
        combined = LogicalExpr.combine_conjuncts(predicates)
        combined ? Plan::Filter.new(plan, combined) : plan
      end

      # Returns `true` if `expr` contains an `IN (subquery)`, `EXISTS`, or scalar
      # subquery anywhere in its AST.
      private def contains_subquery?(expr : SqlExpr) : Bool
        case expr
        when SqlInSubquery, SqlExists then true
        when SqlUnary                 then contains_subquery?(expr.expr)
        else                               contains_scalar_subquery?(expr)
        end
      end

      # The planned inner side of a correlated subquery. Predicates on inner
      # columns only are already part of `plan`.
      private record CorrelatedInput,
        plan : LogicalPlan,
        scope : RelationScope,
        # Equality predicates as `{outer column, inner column}`.
        pairs : Array({String, String}),
        # Every other predicate that mentions an outer column.
        residual : Array(SqlExpr)

      # Plans the `FROM` and `WHERE` of a subquery that references columns of
      # `outer`, or returns `nil` if it is uncorrelated or not a plain `SELECT`.
      private def plan_correlated_input(
        subquery : Query,
        outer : LogicalPlan,
        outer_scope : RelationScope,
      ) : CorrelatedInput?
        return nil unless subquery.set_ops.empty? && subquery.ctes.empty? && subquery.limit.nil? && subquery.offset.nil?
        sel = subquery.select
        where = sel.selection
        return nil unless sel.from && where && sel.group_by.empty? && sel.having.nil?

        from_plan, inner_scope, inner_win = plan_from(sel)
        return nil if inner_win
        inner_schema = from_plan.schema

        # A column belongs to the outer query only if the inner scope lacks it.
        outer_column = ->(ident : SqlIdent) do
          inner = resolve_ident_in_side(ident, inner_schema, inner_scope)
          inner ? nil : resolve_ident_in_side(ident, outer.schema, outer_scope)
        end

        pairs = [] of {String, String}
        residual = [] of SqlExpr
        inner_only : SqlExpr? = nil
        split_sql_and(where).each do |piece|
          idents = [] of SqlIdent
          collect_idents(piece, idents)
          if idents.none? { |ident| outer_column.call(ident) }
            inner_only = (prev = inner_only) ? SqlBinary.new(prev, SqlParser::BinaryOp::And, piece) : piece
          elsif pair = correlated_equality(piece, inner_schema, inner_scope, outer_column)
            pairs << pair
          else
            residual << piece
          end
        end
        return nil if pairs.empty? && residual.empty?

        inner_plan = inner_only ? apply_where_with_subqueries(from_plan, inner_scope, inner_only) : from_plan
        CorrelatedInput.new(inner_plan, inner_scope, pairs, residual)
      end

      # Extracts an `{outer_col, inner_col}` equality pair from a binary `=`
      # predicate if one side resolves in the outer query and the other in the inner.
      private def correlated_equality(
        expr : SqlExpr,
        inner_schema : Arrow::Schema,
        inner_scope : RelationScope,
        outer_column : SqlIdent -> String?,
      ) : {String, String}?
        return nil unless expr.is_a?(SqlBinary) && expr.op.eq?
        a = expr.left
        b = expr.right
        return nil unless a.is_a?(SqlIdent) && b.is_a?(SqlIdent)
        a, b = b, a unless outer_column.call(a)
        outer_col = outer_column.call(a)
        inner_col = resolve_ident_in_side(b, inner_schema, inner_scope)
        outer_col && inner_col ? {outer_col, inner_col} : nil
      end

      # Collects the column references of `expr`, not descending into nested subqueries.
      private def collect_idents(expr : SqlExpr, into : Array(SqlIdent)) : Nil
        case expr
        when SqlIdent                                then into << expr
        when SqlBinary, SqlExtendedBinary            then collect_idents(expr.left, into); collect_idents(expr.right, into)
        when SqlUnary, SqlCast, SqlIsNull, SqlIsBool then collect_idents(expr.expr, into)
        when SqlInSubquery                           then collect_idents(expr.expr, into)
        when SqlArrayLiteral                         then expr.elements.each { |e| collect_idents(e, into) }
        when SqlSubscript                            then collect_idents(expr.expr, into); collect_idents(expr.index, into)
        when SqlLike                                 then collect_idents(expr.expr, into); collect_idents(expr.pattern, into)
        when SqlBetween                              then {expr.expr, expr.low, expr.high}.each { |e| collect_idents(e, into) }
        when SqlInList
          collect_idents(expr.expr, into)
          expr.list.each { |e| collect_idents(e, into) }
        when SqlCase
          expr.branches.each do |c, v|
            collect_idents(c, into)
            collect_idents(v, into)
          end
          expr.else_expr.try { |e| collect_idents(e, into) }
        when SqlFunction
          expr.args.each { |a| collect_idents(a, into) }
          expr.filter.try { |f| collect_idents(f, into) }
        end
      end

      # Joins `outer` to a correlated subquery on `keys` (a semi or anti join),
      # returning the columns of `outer` unchanged.
      private def join_correlated(
        outer : LogicalPlan,
        outer_scope : RelationScope,
        input : CorrelatedInput,
        keys : Array({String, String}),
        join_type : JoinType,
      ) : LogicalPlan
        inner = input.plan
        filter : LogicalExpr? = nil
        unless input.residual.empty?
          # Rename inner columns so the filter can tell them apart from outer ones.
          id = @subq_counter += 1
          renamed = {} of String => String
          exprs = inner.schema.fields.map_with_index do |f, i|
            renamed[f.name] = "__corr_#{id}_#{i}"
            ColumnExpr.new(f.name).alias(renamed[f.name]).as(LogicalExpr)
          end
          inner = Plan::Projection.new(inner, exprs)
          keys = keys.map { |outer_col, inner_col| {outer_col, renamed[inner_col]} }

          scope = RelationScope.new
          scope.aliases.merge!(outer_scope.aliases)
          input.scope.aliases.each do |name, cols|
            scope.aliases[name] = cols.transform_values { |col| renamed[col]? || col }
          end
          scope.columns.merge!(renamed)
          both = Arrow::Schema.new(outer.schema.fields + inner.schema.fields)
          filter = LogicalExpr.combine_conjuncts(input.residual.map { |e| plan_expr(e, both, scope) })
        end

        left, right, join_keys, _ = coerce_join_keys(outer, inner, keys)
        joined = Plan::Join.new(left, right, join_keys, join_type, filter: filter)
        return joined if left.same?(outer)
        Plan::Projection.new(joined, outer.schema.fields.map { |f| ColumnExpr.new(f.name).as(LogicalExpr) })
      end

      # Plans an `IN (subquery)` or `NOT IN (subquery)` predicate, attempting
      # correlated decorrelation first and otherwise lowering to a semi/anti join
      # (with SQL 3-valued logic handling for `NULL`s in `NOT IN`).
      private def apply_in_subquery(
        outer : LogicalPlan,
        scope : RelationScope,
        in_sub : SqlInSubquery,
      ) : LogicalPlan
        # Try correlated IN / NOT IN decorrelation first
        if decorrelated = try_decorrelate_in_subquery(outer, scope, in_sub)
          return decorrelated
        end

        orig_cols = outer.schema.column_names
        lhs_expr = plan_expr(in_sub.expr, outer.schema, scope)
        sub_plan = plan_query(in_sub.subquery)
        unless sub_plan.schema.size == 1
          raise SchemaError.new("IN subquery must return exactly 1 column, got #{sub_plan.schema.size}")
        end

        sub_col = sub_plan.schema[0].name
        lhs_dt = lhs_expr.data_type(outer.schema)
        rhs_dt = sub_plan.schema[0].data_type
        common_dt = lhs_dt == rhs_dt ? lhs_dt : TypeCoercion.common_type(lhs_dt, rhs_dt)

        work_outer = outer
        lhs_key_col : String
        added_temp_lhs = false
        if lhs_expr.is_a?(ColumnExpr) && lhs_dt == common_dt
          lhs_key_col = lhs_expr.name
        else
          lhs_key_col = "__in_lhs_#{@subq_counter += 1}"
          added_temp_lhs = true
          exprs = outer.schema.fields.map { |f| ColumnExpr.new(f.name).as(LogicalExpr) }
          casted_lhs = lhs_dt == common_dt ? lhs_expr : CastExpr.new(lhs_expr, common_dt)
          exprs << casted_lhs.alias(lhs_key_col)
          work_outer = Plan::Projection.new(outer, exprs)
        end

        work_sub = if rhs_dt == common_dt
                     sub_plan
                   else
                     Plan::Projection.new(sub_plan, [CastExpr.new(ColumnExpr.new(sub_col), common_dt).alias(sub_col).as(LogicalExpr)])
                   end

        result : LogicalPlan = if in_sub.negated?
          # SQL NOT IN 3VL semantics:
          # - If subquery is empty (total_cnt == 0): ALL outer rows pass (even when lhs IS NULL).
          # - If subquery contains any NULL (total_cnt != non_null_cnt): 0 rows pass.
          # - Otherwise (total_cnt > 0 and no NULLs): pass iff lhs IS NOT NULL and not matched in LeftAnti.
          anti = Plan::Join.new(work_outer, work_sub, [{lhs_key_col, sub_col}], JoinType::LeftAnti)
          total_cnt_col = "__notin_total_#{@subq_counter += 1}"
          non_null_cnt_col = "__notin_nonnull_#{@subq_counter += 1}"
          sub_stats = Plan::Aggregate.new(
            work_sub,
            [] of LogicalExpr,
            [
              AggregateExpr.new(AggregateFunc::CountAll, nil).alias(total_cnt_col).as(LogicalExpr),
              AggregateExpr.new(AggregateFunc::Count, ColumnExpr.new(sub_col)).alias(non_null_cnt_col).as(LogicalExpr),
            ]
          )
          crossed = Plan::CrossJoin.new(anti, sub_stats)
          empty_sub = BinaryExpr.new(ColumnExpr.new(total_cnt_col), BinaryOp::Eq, LiteralExpr.new(ScalarValue.from(0_i64)))
          no_sub_nulls = BinaryExpr.new(ColumnExpr.new(total_cnt_col), BinaryOp::Eq, ColumnExpr.new(non_null_cnt_col))
          lhs_not_null = IsNullExpr.new(ColumnExpr.new(lhs_key_col), negated: true)
          cond = BinaryExpr.new(empty_sub, BinaryOp::Or, BinaryExpr.new(no_sub_nulls, BinaryOp::And, lhs_not_null))
          Plan::Filter.new(crossed, cond)
        else
          Plan::Join.new(work_outer, work_sub, [{lhs_key_col, sub_col}], JoinType::LeftSemi)
        end

        if added_temp_lhs || result.schema.column_names != orig_cols
          trim = orig_cols.map { |c| ColumnExpr.new(c).as(LogicalExpr) }
          result = Plan::Projection.new(result, trim)
        end
        result
      end

      # Attempts to decorrelate a correlated `IN` / `NOT IN` subquery into a
      # `LeftSemi` or `LeftAnti` join, returning `nil` if the subquery is
      # uncorrelated or not eligible.
      private def try_decorrelate_in_subquery(
        outer : LogicalPlan,
        outer_scope : RelationScope,
        in_sub : SqlInSubquery,
      ) : LogicalPlan?
        sub_sel = in_sub.subquery.select
        return nil unless sub_sel.projection.size == 1 && (sub_val_item = sub_sel.projection[0]).is_a?(ExprItem)
        return nil if contains_aggregate?(sub_val_item.expr)
        input = plan_correlated_input(in_sub.subquery, outer, outer_scope)
        return nil unless input
        inner_plan = input.plan

        orig_cols = outer.schema.column_names
        lhs_expr = plan_expr(in_sub.expr, outer.schema, outer_scope)
        rhs_expr = plan_expr(sub_val_item.expr, inner_plan.schema, input.scope)

        lhs_dt = lhs_expr.data_type(outer.schema)
        rhs_dt = rhs_expr.data_type(inner_plan.schema)
        common_dt = lhs_dt == rhs_dt ? lhs_dt : TypeCoercion.common_type(lhs_dt, rhs_dt)

        work_outer = outer
        lhs_key_col : String
        added_temp_lhs = false
        if lhs_expr.is_a?(ColumnExpr) && lhs_dt == common_dt
          lhs_key_col = lhs_expr.name
        else
          lhs_key_col = "__corr_in_lhs_#{@subq_counter += 1}"
          added_temp_lhs = true
          exprs = outer.schema.fields.map { |f| ColumnExpr.new(f.name).as(LogicalExpr) }
          casted_lhs = lhs_dt == common_dt ? lhs_expr : CastExpr.new(lhs_expr, common_dt)
          exprs << casted_lhs.alias(lhs_key_col)
          work_outer = Plan::Projection.new(outer, exprs)
        end

        rhs_val_col = "__corr_in_rhs_#{@subq_counter += 1}"
        inner_proj = inner_plan.schema.fields.map { |f| ColumnExpr.new(f.name).as(LogicalExpr) }
        casted_rhs = rhs_dt == common_dt ? rhs_expr : CastExpr.new(rhs_expr, common_dt)
        inner_proj << casted_rhs.alias(rhs_val_col)
        work_inner = Plan::Projection.new(inner_plan, inner_proj)

        all_keys = input.pairs + [{lhs_key_col, rhs_val_col}]
        jtype = in_sub.negated? ? JoinType::LeftAnti : JoinType::LeftSemi
        result = join_correlated(work_outer, outer_scope, input.copy_with(plan: work_inner), all_keys, jtype)
        if added_temp_lhs || result.schema.column_names != orig_cols
          trim = orig_cols.map { |c| ColumnExpr.new(c).as(LogicalExpr) }
          result = Plan::Projection.new(result, trim)
        end
        result
      end

      # Plans an `EXISTS` or `NOT EXISTS` subquery, lowering correlated subqueries
      # to a `LeftSemi`/`LeftAnti` join and uncorrelated ones to a `LIMIT 1` count
      # check cross-joined with `outer`.
      private def apply_exists_subquery(
        outer : LogicalPlan,
        outer_scope : RelationScope,
        subquery : Query,
        negated : Bool,
      ) : LogicalPlan
        # An ungrouped aggregate always returns a row, so it is not a plain existence check.
        aggregates = subquery.select.projection.any? { |item| item.is_a?(ExprItem) && contains_aggregate?(item.expr) }
        if !aggregates && (input = plan_correlated_input(subquery, outer, outer_scope))
          return join_correlated(outer, outer_scope, input, input.pairs, negated ? JoinType::LeftAnti : JoinType::LeftSemi)
        end

        # Uncorrelated EXISTS: check if subquery produces >= 1 row
        orig_cols = outer.schema.column_names
        sub_plan = plan_query(subquery)
        cnt_col = "__exists_cnt_#{@subq_counter += 1}"
        exists_agg = Plan::Aggregate.new(
          Plan::Limit.new(sub_plan, 0_i64, 1_i64),
          [] of LogicalExpr,
          [AggregateExpr.new(AggregateFunc::CountAll, nil).alias(cnt_col).as(LogicalExpr)]
        )
        crossed = Plan::CrossJoin.new(outer, exists_agg)
        cond = if negated
                 BinaryExpr.new(ColumnExpr.new(cnt_col), BinaryOp::Eq, LiteralExpr.new(ScalarValue.from(0_i64)))
               else
                 BinaryExpr.new(ColumnExpr.new(cnt_col), BinaryOp::Gt, LiteralExpr.new(ScalarValue.from(0_i64)))
               end
        filtered = Plan::Filter.new(crossed, cond)
        trim = orig_cols.map { |c| ColumnExpr.new(c).as(LogicalExpr) }
        Plan::Projection.new(filtered, trim)
      end

      # Returns `true` if `expr` contains a nested `SqlSubquery` expression.
      private def contains_scalar_subquery?(expr : SqlExpr) : Bool
        case expr
        when SqlSubquery       then true
        when SqlBinary         then contains_scalar_subquery?(expr.left) || contains_scalar_subquery?(expr.right)
        when SqlExtendedBinary then contains_scalar_subquery?(expr.left) || contains_scalar_subquery?(expr.right)
        when SqlUnary          then contains_scalar_subquery?(expr.expr)
        when SqlCast           then contains_scalar_subquery?(expr.expr)
        when SqlIsNull         then contains_scalar_subquery?(expr.expr)
        when SqlIsBool         then contains_scalar_subquery?(expr.expr)
        when SqlArrayLiteral   then expr.elements.any? { |e| contains_scalar_subquery?(e) }
        when SqlSubscript      then contains_scalar_subquery?(expr.expr) || contains_scalar_subquery?(expr.index)
        when SqlLike           then contains_scalar_subquery?(expr.expr) || contains_scalar_subquery?(expr.pattern)
        when SqlBetween        then contains_scalar_subquery?(expr.expr) || contains_scalar_subquery?(expr.low) || contains_scalar_subquery?(expr.high)
        when SqlInList         then contains_scalar_subquery?(expr.expr) || expr.list.any? { |e| contains_scalar_subquery?(e) }
        when SqlCase
          expr.branches.any? { |c, v| contains_scalar_subquery?(c) || contains_scalar_subquery?(v) } ||
            (expr.else_expr ? contains_scalar_subquery?(expr.else_expr.not_nil!) : false)
        when SqlFunction then expr.args.any? { |a| contains_scalar_subquery?(a) }
        else                  false
        end
      end

      # Rewrites all scalar subqueries in `expr` into `LEFT JOIN`ed columns on
      # `plan` (decorrelating correlated subqueries and enforcing single-row
      # cardinality on uncorrelated ones), returning the rewritten expression and
      # augmented plan.
      private def rewrite_scalar_subqueries(
        expr : SqlExpr,
        plan : LogicalPlan,
        scope : RelationScope,
      ) : {SqlExpr, LogicalPlan}
        case expr
        when SqlSubquery
          # Try correlated scalar subquery decorrelation first
          if corr = try_decorrelate_scalar_subquery(expr.query, plan, scope)
            return corr
          end

          sub_plan = plan_query(expr.query)
          unless sub_plan.schema.size == 1
            raise SchemaError.new("Scalar subquery must return exactly 1 column, got #{sub_plan.schema.size}")
          end
          id = @subq_counter += 1
          val_col = "__subq_val_#{id}"
          key_col = "__subq_key_#{id}"
          sub_src_col = sub_plan.schema[0].name

          # Enforce SQL scalar cardinality (0 or 1 row; >1 row raises ExecutionError)
          sub_checked = Plan::ScalarSubqueryCheck.new(sub_plan)
          outer_cols = plan.schema.fields.map { |f| ColumnExpr.new(f.name).as(LogicalExpr) }
          outer_cols << LiteralExpr.new(ScalarValue.from(1_i64)).alias(key_col)
          outer_with_key = Plan::Projection.new(plan, outer_cols)

          sub_with_key = Plan::Projection.new(sub_checked, [
            ColumnExpr.new(sub_src_col).alias(val_col).as(LogicalExpr),
            LiteralExpr.new(ScalarValue.from(1_i64)).alias(key_col).as(LogicalExpr),
          ])

          joined = Plan::Join.new(outer_with_key, sub_with_key, [{key_col, key_col}], JoinType::Left)
          keep = plan.schema.fields.map { |f| ColumnExpr.new(f.name).as(LogicalExpr) }
          keep << ColumnExpr.new(val_col)
          new_plan = Plan::Projection.new(joined, keep)
          {SqlIdent.new([val_col]).as(SqlExpr), new_plan.as(LogicalPlan)}
        when SqlBinary
          nl, plan = rewrite_scalar_subqueries(expr.left, plan, scope)
          nr, plan = rewrite_scalar_subqueries(expr.right, plan, scope)
          {SqlBinary.new(nl, expr.op, nr).as(SqlExpr), plan}
        when SqlExtendedBinary
          nl, plan = rewrite_scalar_subqueries(expr.left, plan, scope)
          nr, plan = rewrite_scalar_subqueries(expr.right, plan, scope)
          {SqlExtendedBinary.new(nl, expr.op, nr).as(SqlExpr), plan}
        when SqlUnary
          ni, plan = rewrite_scalar_subqueries(expr.expr, plan, scope)
          {SqlUnary.new(expr.op, ni).as(SqlExpr), plan}
        when SqlCast
          ni, plan = rewrite_scalar_subqueries(expr.expr, plan, scope)
          {SqlCast.new(ni, expr.data_type).as(SqlExpr), plan}
        when SqlIsNull
          ni, plan = rewrite_scalar_subqueries(expr.expr, plan, scope)
          {SqlIsNull.new(ni, expr.negated?).as(SqlExpr), plan}
        when SqlIsBool
          ni, plan = rewrite_scalar_subqueries(expr.expr, plan, scope)
          {SqlIsBool.new(ni, expr.expected?, expr.negated?).as(SqlExpr), plan}
        when SqlLike
          ne, plan = rewrite_scalar_subqueries(expr.expr, plan, scope)
          np, plan = rewrite_scalar_subqueries(expr.pattern, plan, scope)
          {SqlLike.new(ne, np, expr.case_insensitive?, expr.negated?, expr.escape).as(SqlExpr), plan}
        when SqlBetween
          ne, plan = rewrite_scalar_subqueries(expr.expr, plan, scope)
          nl, plan = rewrite_scalar_subqueries(expr.low, plan, scope)
          nh, plan = rewrite_scalar_subqueries(expr.high, plan, scope)
          {SqlBetween.new(ne, nl, nh, expr.negated?).as(SqlExpr), plan}
        when SqlInList
          ne, plan = rewrite_scalar_subqueries(expr.expr, plan, scope)
          new_list = expr.list.map do |it|
            ni, plan = rewrite_scalar_subqueries(it, plan, scope)
            ni
          end
          {SqlInList.new(ne, new_list, expr.negated?).as(SqlExpr), plan}
        when SqlCase
          new_branches = expr.branches.map do |c, v|
            nc, plan = rewrite_scalar_subqueries(c, plan, scope)
            nv, plan = rewrite_scalar_subqueries(v, plan, scope)
            {nc, nv}
          end
          new_else = if e = expr.else_expr
                       ne, plan = rewrite_scalar_subqueries(e, plan, scope)
                       ne
                     else
                       nil
                     end
          {SqlCase.new(new_branches, new_else).as(SqlExpr), plan}
        when SqlFunction
          new_args = expr.args.map do |a|
            na, plan = rewrite_scalar_subqueries(a, plan, scope)
            na
          end
          {SqlFunction.new(expr.name, new_args, expr.wildcard?, expr.over, expr.distinct?, expr.filter, expr.order_by).as(SqlExpr), plan}
        else
          {expr, plan}
        end
      end

      # Attempts to decorrelate a correlated scalar subquery (with or without
      # aggregates) into a grouped `LEFT JOIN` on the correlated equality keys,
      # returning `{replacement_ident, augmented_plan}` or `nil` if not eligible.
      private def try_decorrelate_scalar_subquery(
        subq : Query,
        outer : LogicalPlan,
        outer_scope : RelationScope,
      ) : {SqlExpr, LogicalPlan}?
        sub_sel = subq.select
        return nil unless sub_sel.projection.size == 1 && sub_sel.projection[0].is_a?(ExprItem)
        input = plan_correlated_input(subq, outer, outer_scope)
        return nil unless input
        unless input.residual.empty?
          raise UnsupportedError.new("Correlated scalar subqueries only support equality predicates on outer columns")
        end
        inner_plan = input.plan
        inner_scope = input.scope
        corr_pairs = input.pairs

        id = @subq_counter += 1
        val_col = "__corr_subq_val_#{id}"
        proj_item = sub_sel.projection[0].as(ExprItem)
        is_count_only = proj_item.expr.is_a?(SqlFunction) && proj_item.expr.as(SqlFunction).name.upcase == "COUNT"

        rhs_plan : LogicalPlan
        join_keys = [] of {String, String}

        if contains_aggregate?(proj_item.expr)
          # Group inner_plan by the correlated inner columns
          group_exprs = [] of LogicalExpr
          group_names = {} of String => String
          corr_pairs.each_with_index do |(lcol, rcol), idx|
            rk_alias = "__corr_key_#{id}_#{idx}"
            group_exprs << ColumnExpr.new(rcol).alias(rk_alias)
            group_names[ColumnExpr.new(rcol).to_s] = rk_alias
            join_keys << {lcol, rk_alias}
          end
          agg_exprs = [] of LogicalExpr
          agg_by_key = {} of String => String
          extract_aggregates(proj_item.expr, inner_plan.schema, inner_scope, agg_exprs, agg_by_key)
          agg_plan = Plan::Aggregate.new(inner_plan, group_exprs, agg_exprs)
          val_expr = plan_post_agg_expr(proj_item.expr, inner_plan.schema, agg_plan.schema, inner_scope, group_names, agg_by_key)
          rhs_proj = corr_pairs.each_with_index.map { |_, idx| ColumnExpr.new("__corr_key_#{id}_#{idx}").as(LogicalExpr) }.to_a
          rhs_proj << val_expr.alias(val_col)
          rhs_plan = Plan::Projection.new(agg_plan, rhs_proj)
        else
          val_expr = plan_expr(proj_item.expr, inner_plan.schema, inner_scope)
          rhs_proj = [] of LogicalExpr
          corr_pairs.each_with_index do |(lcol, rcol), idx|
            rk_alias = "__corr_key_#{id}_#{idx}"
            rhs_proj << ColumnExpr.new(rcol).alias(rk_alias)
            join_keys << {lcol, rk_alias}
          end
          rhs_proj << val_expr.alias(val_col)
          rhs_plan = Plan::Projection.new(inner_plan, rhs_proj)
        end

        work_outer, work_rhs, join_keys, _ = coerce_join_keys(outer, rhs_plan, join_keys)
        joined = Plan::Join.new(work_outer, work_rhs, join_keys, JoinType::Left)
        keep = outer.schema.fields.map { |f| ColumnExpr.new(f.name).as(LogicalExpr) }
        if is_count_only
          # SQL COUNT in correlated scalar subquery returns 0 when no inner rows match
          coalesced = CaseExpr.new(
            [{IsNullExpr.new(ColumnExpr.new(val_col), true).as(LogicalExpr), ColumnExpr.new(val_col).as(LogicalExpr)}],
            LiteralExpr.new(ScalarValue.from(0_i64)).as(LogicalExpr),
          )
          keep << coalesced.alias(val_col)
        else
          keep << ColumnExpr.new(val_col)
        end
        new_plan = Plan::Projection.new(joined, keep)
        {SqlIdent.new([val_col]).as(SqlExpr), new_plan.as(LogicalPlan)}
      end

      # Plans a `FROM` table factor (named table/CTE, derived subquery, inline
      # `VALUES`, table-valued function, or streaming `TUMBLE`/`HOP` window TVF),
      # returning `{plan, scope, optional_window_spec}`.
      private def plan_table_factor(factor : TableFactor) : {LogicalPlan, RelationScope, WindowSpec?}
        scope = RelationScope.new
        case factor
        when NamedTable
          cte_key = norm_name(factor.reference.table)
          if factor.reference.catalog.nil? && factor.reference.schema.nil? && (cte_plan = @ctes[factor.reference.table]? || @ctes[cte_key]?)
            eff_plan = apply_column_aliases(cte_plan, factor.column_aliases.map { |c| norm_name(c) })
            alias_name = norm_name(factor.alias_name || factor.reference.table)
            scope.register(alias_name, eff_plan.schema)
            return {eff_plan, scope, nil}
          end

          provider = resolve_table_with_norm(factor.reference)
          scan : LogicalPlan = Plan::TableScan.new(factor.reference.to_s, provider)
          scan = apply_column_aliases(scan, factor.column_aliases.map { |c| norm_name(c) })
          alias_name = norm_name(factor.alias_name || factor.reference.table)
          scope.register(alias_name, scan.schema)
          {scan, scope, nil}
        when SubqueryTable
          sub_plan = plan_query(factor.query)
          sub_plan = apply_column_aliases(sub_plan, factor.column_aliases.map { |c| norm_name(c) })
          scope.register(norm_name(factor.alias_name), sub_plan.schema)
          {sub_plan, scope, nil}
        when ValuesTable
          col_aliases = factor.column_aliases.map { |c| norm_name(c) }
          val_plan = plan_values(factor.rows, col_aliases)
          if al = factor.alias_name
            scope.register(norm_name(al), val_plan.schema)
          end
          {val_plan, scope, nil}
        when TableFunctionFactor
          udtf = @session.udtf?(factor.name) || raise UnsupportedError.new("Unknown table function #{factor.name.inspect}")
          arg_vals = factor.args.map { |a| eval_const_scalar(a) }
          provider = udtf.call(arg_vals, @session.memory_pool)
          tvf_scan : LogicalPlan = Plan::TableScan.new(factor.name, provider)
          tvf_scan = apply_column_aliases(tvf_scan, factor.column_aliases.map { |c| norm_name(c) })
          alias_name = norm_name(factor.alias_name || factor.name)
          scope.register(alias_name, tvf_scan.schema)
          {tvf_scan, scope, nil}
        when WindowTvf
          inner_plan, inner_scope, _ = plan_table_factor(factor.table)
          if al = factor.alias_name
            inner_scope.register(norm_name(al), inner_plan.schema)
          end
          win : WindowSpec = if factor.kind.tumble?
            TumbleWindow.new(factor.time_col, factor.size_ns)
          else
            HopWindow.new(factor.time_col, factor.size_ns, factor.slide_ns.not_nil!)
          end
          {inner_plan, inner_scope, win}
        else
          raise UnsupportedError.new("Unsupported FROM relation #{factor.class}")
        end
      end

      # Evaluates a constant SQL expression (literal, negated literal, or interval)
      # into a `ScalarValue` for table-valued function arguments.
      private def eval_const_scalar(expr : SqlExpr) : ScalarValue
        case expr
        when SqlLiteral
          ScalarValue.from(expr.value)
        when SqlUnary
          if expr.op.neg?
            v = eval_const_scalar(expr.expr).value
            case v
            when Int64   then ScalarValue.from(-v)
            when Int32   then ScalarValue.from(-v)
            when Float64 then ScalarValue.from(-v)
            else              raise UnsupportedError.new("Cannot negate #{v.class} in table function argument")
            end
          else
            v = eval_const_scalar(expr.expr).value
            ScalarValue.from(!v.as(Bool))
          end
        when SqlInterval
          ScalarValue.interval(map_interval(expr))
        else
          raise UnsupportedError.new("Table function arguments must be constant expressions, got #{expr.class}")
        end
      end

      # Plans a `JOIN` clause (including `NATURAL`, `USING`, equi-joins, streaming
      # event-time interval bounds, and non-equi/residual `ON` predicates),
      # returning the joined plan and merged `RelationScope`.
      private def plan_join(
        left : LogicalPlan,
        left_scope : RelationScope,
        right : LogicalPlan,
        right_scope : RelationScope,
        jc : JoinClause,
      ) : {LogicalPlan, RelationScope}
        # Handle NATURAL JOIN and USING (col1, col2)
        using_cols = if jc.natural?
                       right_names = right.schema.column_names.to_set
                       left.schema.column_names.select { |c| right_names.includes?(c) }
                     elsif !jc.using_columns.empty?
                       jc.using_columns.map { |c| norm_name(c) }
                     else
                       nil
                     end

        if ucols = using_cols
          if ucols.empty?
            # NATURAL JOIN with no shared columns degrades to CROSS JOIN per SQL standard
            cross = Plan::CrossJoin.new(left, right)
            merged = RelationScope.new
            merged.merge_cross_join(left_scope, right_scope, cross)
            return {cross, merged}
          end
          equi = ucols.map do |c|
            lc = lookup_schema_column(left.schema, c) || raise SchemaError.new("USING column #{c.inspect} not found in left table")
            rc = lookup_schema_column(right.schema, c) || raise SchemaError.new("USING column #{c.inspect} not found in right table")
            {lc, rc}
          end
          work_left, work_right, coerced_equi, temp_cols = coerce_join_keys(left, right, equi)
          join_plan = Plan::Join.new(work_left, work_right, coerced_equi, map_join_type(jc.join_type))
          merged_scope = RelationScope.new
          merged_scope.merge_join(left_scope, right_scope, join_plan)

          # Coalesce USING columns and drop duplicate right-side copies (and any temporary key cast cols)
          using_set = equi.map { |l, _| l }.to_set
          right_drop = Set(String).new
          right_pair_by_left = {} of String => String
          equi.each do |lc, rc|
            r_idx = right.schema.index_of(rc)
            r_out = join_plan.right_output_names[r_idx]
            right_drop.add(r_out)
            right_pair_by_left[lc] = r_out
          end

          proj = [] of LogicalExpr
          join_plan.schema.fields.each do |f|
            next if right_drop.includes?(f.name) || temp_cols.includes?(f.name)
            if using_set.includes?(f.name) && (jc.join_type.right? || jc.join_type.full?)
              r_out = right_pair_by_left[f.name]
              coalesced = CaseExpr.new(
                [{IsNullExpr.new(ColumnExpr.new(f.name), true).as(LogicalExpr), ColumnExpr.new(f.name).as(LogicalExpr)}],
                ColumnExpr.new(r_out).as(LogicalExpr),
              )
              proj << coalesced.alias(f.name)
            else
              proj << ColumnExpr.new(f.name)
            end
          end

          # Remap right_scope aliases for USING columns to point to the coalesced left column name
          right_scope.aliases.each_key do |al|
            if tbl_map = merged_scope.aliases[al]?
              equi.each do |lc, rc|
                tbl_map[rc] = lc
              end
            end
          end

          return {Plan::Projection.new(join_plan, proj), merged_scope}
        end

        conjuncts = split_sql_and(jc.condition.not_nil!)
        equi_keys = [] of {String, String}
        residual = [] of SqlExpr
        interval : IntervalBound? = nil

        # Track directional event-time bounds for interval extraction:
        # `left.ts - right.ts >= lower_ns` and `left.ts - right.ts <= upper_ns`
        iv_left_col : String? = nil
        iv_right_col : String? = nil
        iv_lower : Int64? = nil
        iv_upper : Int64? = nil
        iv_pieces = [] of SqlExpr

        conjuncts.each do |c|
          # Expand `a BETWEEN lo AND hi` into `a >= lo` and `a <= hi` for interval detection
          expanded = if c.is_a?(SqlBetween) && !c.negated?
                       [
                         SqlBinary.new(c.expr, SqlParser::BinaryOp::Gte, c.low),
                         SqlBinary.new(c.expr, SqlParser::BinaryOp::Lte, c.high),
                       ] of SqlExpr
                     else
                       [c] of SqlExpr
                     end

          expanded.each do |piece|
            if pair = try_extract_equi_pair(piece, left.schema, left_scope, right.schema, right_scope)
              equi_keys << pair
            elsif bound_part = try_extract_interval_bound(piece, left.schema, left_scope, right.schema, right_scope)
              lcol, rcol, is_lower, ns = bound_part
              if (iv_left_col.nil? || iv_left_col == lcol) && (iv_right_col.nil? || iv_right_col == rcol)
                iv_left_col ||= lcol
                iv_right_col ||= rcol
                iv_pieces << piece
                if is_lower
                  iv_lower = iv_lower ? Math.max(iv_lower.not_nil!, ns) : ns
                else
                  iv_upper = iv_upper ? Math.min(iv_upper.not_nil!, ns) : ns
                end
              else
                residual << piece
              end
            else
              residual << piece
            end
          end
        end

        if !equi_keys.empty? && iv_left_col && iv_right_col && iv_lower && iv_upper
          interval = IntervalBound.new(iv_left_col, iv_right_col, iv_lower, iv_upper)
        else
          # Never drop non-interval or one-sided timestamp predicates; push them into residual filter
          residual.concat(iv_pieces)
        end

        work_left, work_right, coerced_equi, temp_cols = coerce_join_keys(left, right, equi_keys)

        q_join_type = map_join_type(jc.join_type)
        if !residual.empty? && (!jc.join_type.inner? || coerced_equi.empty?)
          # Non-equi join or outer join with residual ON filter -> Plan::Join(filter: ...) -> NestedLoopJoinExec!
          temp_join = Plan::Join.new(work_left, work_right, coerced_equi, q_join_type, interval, filter: LiteralExpr.new(ScalarValue.from(true)))
          merged_scope = RelationScope.new
          merged_scope.merge_join(left_scope, right_scope, temp_join)
          res_exprs = residual.map { |r| plan_expr(r, temp_join.schema, merged_scope) }
          combined = LogicalExpr.combine_conjuncts(res_exprs)
          result : LogicalPlan = Plan::Join.new(work_left, work_right, coerced_equi, q_join_type, interval, filter: combined)
          result = trim_temp_columns(result, temp_cols) unless temp_cols.empty?
          return {result, merged_scope}
        end

        join_plan = Plan::Join.new(work_left, work_right, coerced_equi, q_join_type, interval)
        merged_scope = RelationScope.new
        merged_scope.merge_join(left_scope, right_scope, join_plan)

        result = join_plan.as(LogicalPlan)
        unless residual.empty?
          res_exprs = residual.map { |r| plan_expr(r, result.schema, merged_scope) }
          if combined = LogicalExpr.combine_conjuncts(res_exprs)
            result = Plan::Filter.new(result, combined)
          end
        end
        result = trim_temp_columns(result, temp_cols) unless temp_cols.empty?

        {result, merged_scope}
      end

      # Inserts temporary cast projections on `left` and/or `right` whenever
      # corresponding `equi_keys` have differing Arrow data types, returning the
      # coerced plans, updated key pairs, and set of temporary column names.
      private def coerce_join_keys(
        left : LogicalPlan,
        right : LogicalPlan,
        equi_keys : Array({String, String}),
      ) : {LogicalPlan, LogicalPlan, Array({String, String}), Set(String)}
        temp_cols = Set(String).new
        return {left, right, equi_keys, temp_cols} if equi_keys.empty?

        left_extras = [] of LogicalExpr
        right_extras = [] of LogicalExpr
        new_keys = Array({String, String}).new(equi_keys.size)

        equi_keys.each do |lc, rc|
          ldt = left.schema.field(lc).data_type
          rdt = right.schema.field(rc).data_type
          if ldt == rdt
            new_keys << {lc, rc}
          else
            common = TypeCoercion.common_type(ldt, rdt)
            new_lc = lc
            new_rc = rc
            if ldt != common
              new_lc = "__jk_l_#{@subq_counter += 1}"
              left_extras << CastExpr.new(ColumnExpr.new(lc), common).alias(new_lc)
              temp_cols.add(new_lc)
            end
            if rdt != common
              new_rc = "__jk_r_#{@subq_counter += 1}"
              right_extras << CastExpr.new(ColumnExpr.new(rc), common).alias(new_rc)
              temp_cols.add(new_rc)
            end
            new_keys << {new_lc, new_rc}
          end
        end

        work_left = if left_extras.empty?
                      left
                    else
                      exprs = left.schema.fields.map { |f| ColumnExpr.new(f.name).as(LogicalExpr) }
                      exprs.concat(left_extras)
                      Plan::Projection.new(left, exprs).as(LogicalPlan)
                    end

        work_right = if right_extras.empty?
                       right
                     else
                       exprs = right.schema.fields.map { |f| ColumnExpr.new(f.name).as(LogicalExpr) }
                       exprs.concat(right_extras)
                       Plan::Projection.new(right, exprs).as(LogicalPlan)
                     end

        {work_left, work_right, new_keys, temp_cols}
      end

      # Projects out temporary helper columns in `temp_cols` from `plan`.
      private def trim_temp_columns(plan : LogicalPlan, temp_cols : Set(String)) : LogicalPlan
        keep = [] of LogicalExpr
        plan.schema.fields.each do |f|
          keep << ColumnExpr.new(f.name) unless temp_cols.includes?(f.name)
        end
        Plan::Projection.new(plan, keep)
      end

      # Flattens a conjunction tree (`a AND b AND c`) into an array of leaf SQL
      # predicate expressions.
      private def split_sql_and(expr : SqlExpr) : Array(SqlExpr)
        if expr.is_a?(SqlBinary) && expr.op.and?
          split_sql_and(expr.left) + split_sql_and(expr.right)
        else
          [expr] of SqlExpr
        end
      end

      # Extracts a `{left_col, right_col}` equi-join key pair from a binary `=`
      # expression when one identifier resolves on the left side and the other on
      # the right side.
      private def try_extract_equi_pair(
        expr : SqlExpr,
        left_schema : Arrow::Schema,
        left_scope : RelationScope,
        right_schema : Arrow::Schema,
        right_scope : RelationScope,
      ) : {String, String}?
        return nil unless expr.is_a?(SqlBinary) && expr.op.eq?
        return nil unless expr.left.is_a?(SqlIdent) && expr.right.is_a?(SqlIdent)

        l_ident = expr.left.as(SqlIdent)
        r_ident = expr.right.as(SqlIdent)

        l_in_left = resolve_ident_in_side(l_ident, left_schema, left_scope)
        r_in_right = resolve_ident_in_side(r_ident, right_schema, right_scope)
        return {l_in_left, r_in_right} if l_in_left && r_in_right

        l_in_right = resolve_ident_in_side(l_ident, right_schema, right_scope)
        r_in_left = resolve_ident_in_side(r_ident, left_schema, left_scope)
        return {r_in_left, l_in_right} if r_in_left && l_in_right

        nil
      end

      # Extracts event-time interval bounds of the form:
      #   `left_ts >= right_ts [+|- INTERVAL]` -> `{left_col, right_col, true, offset_ns}`
      #   `left_ts <= right_ts [+|- INTERVAL]` -> `{left_col, right_col, false, offset_ns}`
      private def try_extract_interval_bound(
        expr : SqlExpr,
        left_schema : Arrow::Schema,
        left_scope : RelationScope,
        right_schema : Arrow::Schema,
        right_scope : RelationScope,
      ) : {String, String, Bool, Int64}?
        return nil unless expr.is_a?(SqlBinary) && (expr.op.gte? || expr.op.lte?)
        return nil unless expr.left.is_a?(SqlIdent)

        lcol = resolve_ident_in_side(expr.left.as(SqlIdent), left_schema, left_scope)
        return nil unless lcol
        return nil unless left_schema.field(lcol).data_type.kind.timestamp?

        rcol, offset = extract_col_plus_interval(expr.right, right_schema, right_scope)
        return nil unless rcol
        return nil unless right_schema.field(rcol).data_type.kind.timestamp?

        {lcol, rcol, expr.op.gte?, offset}
      end

      # Extracts `{col_name, offset_ns}` from `col`, `col + INTERVAL`, or
      # `col - INTERVAL`, returning `{nil, 0}` if `expr` does not match.
      private def extract_col_plus_interval(
        expr : SqlExpr,
        schema : Arrow::Schema,
        scope : RelationScope,
      ) : {String?, Int64}
        case expr
        when SqlIdent
          {resolve_ident_in_side(expr, schema, scope), 0_i64}
        when SqlBinary
          if (expr.op.add? || expr.op.sub?) && expr.left.is_a?(SqlIdent) && expr.right.is_a?(SqlInterval)
            col = resolve_ident_in_side(expr.left.as(SqlIdent), schema, scope)
            ns = expr.right.as(SqlInterval).total_nanoseconds
            {col, expr.op.add? ? ns : -ns}
          else
            {nil, 0_i64}
          end
        else
          {nil, 0_i64}
        end
      end

      # Resolves a 1- or 2-part `SqlIdent` against a single join side's `schema`
      # and `scope`, returning `nil` if the identifier does not belong to that side.
      private def resolve_ident_in_side(
        ident : SqlIdent,
        schema : Arrow::Schema,
        scope : RelationScope,
      ) : String?
        if ident.parts.size == 2
          qual = norm_name(ident.parts[0], ident.quoted_at?(0))
          name = norm_name(ident.parts[1], ident.quoted_at?(1))
          tbl = scope.aliases[ident.parts[0]]? || scope.aliases[qual]?
          return nil unless tbl
          tbl[ident.parts[1]]? || tbl[name]? || begin
            if @session.config.enable_ident_normalization? && !ident.quoted_at?(1)
              tbl.each { |k, v| return v if k.downcase == name }
            end
            nil
          end
        elsif ident.parts.size == 1
          lookup_schema_column(schema, ident.parts[0], ident.quoted_at?(0))
        else
          nil
        end
      end

      # Resolves a 1-based integer literal (e.g. `ORDER BY 2`) to the
      # corresponding `ColumnExpr` in `schema`, raising `SchemaError` if out of range.
      private def resolve_ordinal_column(expr : SqlExpr, schema : Arrow::Schema) : LogicalExpr?
        return nil unless expr.is_a?(SqlLiteral)
        v = expr.value
        ord = case v
              when Int64 then v
              when Int32 then v.to_i64
              else            return nil
              end
        if ord < 1 || ord > schema.fields.size
          raise SchemaError.new("ORDER BY position #{ord} is out of range (1..#{schema.fields.size})")
        end
        ColumnExpr.new(schema.fields[ord - 1].name)
      end

      # Plans an aggregating `SELECT` (including `GROUP BY` ordinals/aliases,
      # `GROUPING SETS`/`ROLLUP`/`CUBE`, streaming windows, `HAVING`, post-aggregate
      # window functions, and final projection).
      private def plan_aggregate_select(
        input : LogicalPlan,
        scope : RelationScope,
        sel : Select,
        window_spec : WindowSpec?,
        emit_mode : EmitMode? = nil,
      ) : LogicalPlan
        # Handle GROUPING SETS / ROLLUP / CUBE by lowering to UNION ALL of concrete grouping sets
        if sel.group_by.any?(&.is_a?(SqlGroupingSets))
          return plan_grouping_sets_select(input, scope, sel, window_spec, emit_mode)
        end

        in_schema = input.schema

        # Index SELECT item aliases for `GROUP BY alias` resolution
        select_aliases = {} of String => SqlExpr
        sel.projection.each do |item|
          if item.is_a?(ExprItem) && (al = item.alias_name)
            select_aliases[al] = item.expr
          end
        end

        # Resolve GROUP BY items:
        # - Skip `window_start` / `window_end` when a window TVF is active
        # - Support 1-based positional ordinals (`GROUP BY 1, 2`)
        # - Support SELECT alias references (`GROUP BY label`) when not a direct input column
        # - Give non-column expressions clean output names and track both inner & aliased keys
        group_exprs = [] of LogicalExpr
        group_names = {} of String => String
        used_group_cols = Set(String).new

        sel.group_by.each do |g|
          if window_spec && g.is_a?(SqlIdent) && g.parts.size == 1 &&
             (g.parts[0] == "window_start" || g.parts[0] == "window_end")
            next
          end

          preferred_alias : String? = nil
          resolved_sql : SqlExpr = g

          if g.is_a?(SqlLiteral)
            v = g.value
            ord = case v
                  when Int64 then v
                  when Int32 then v.to_i64
                  else            nil
                  end
            if ord
              if ord < 1 || ord > sel.projection.size
                raise SchemaError.new("GROUP BY position #{ord} is out of range (1..#{sel.projection.size})")
              end
              proj_item = sel.projection[ord - 1]
              unless proj_item.is_a?(ExprItem)
                raise SchemaError.new("GROUP BY position #{ord} cannot reference wildcard item")
              end
              raise SchemaError.new("GROUP BY position #{ord} cannot reference an aggregate expression") if contains_aggregate?(proj_item.expr)
              resolved_sql = proj_item.expr
              preferred_alias = proj_item.alias_name
            end
          elsif g.is_a?(SqlIdent) && g.parts.size == 1
            ident_name = g.parts[0]
            if !in_schema.index_of?(ident_name) && (aliased_sql = select_aliases[ident_name]?)
              raise SchemaError.new("GROUP BY alias #{ident_name.inspect} cannot reference an aggregate expression") if contains_aggregate?(aliased_sql)
              resolved_sql = aliased_sql
              preferred_alias = ident_name
            end
          end

          planned = plan_expr(resolved_sql, in_schema, scope)
          if planned.is_a?(ColumnExpr)
            out_col = planned.name
            unless used_group_cols.includes?(out_col)
              used_group_cols.add(out_col)
              group_exprs << planned
            end
            group_names[planned.to_s] = out_col
            group_names[preferred_alias] = out_col if preferred_alias
          else
            base_name = preferred_alias && !used_group_cols.includes?(preferred_alias) ? preferred_alias : "__grp_#{group_exprs.size}"
            out_col = base_name
            while used_group_cols.includes?(out_col)
              out_col = "__grp_#{group_exprs.size}_#{used_group_cols.size}"
            end
            used_group_cols.add(out_col)
            aliased = planned.alias(out_col)
            group_exprs << aliased
            group_names[planned.to_s] = out_col
            group_names[aliased.to_s] = out_col
            group_names[preferred_alias] = out_col if preferred_alias
          end
        end

        # Collect all aggregate expressions from SELECT and HAVING
        agg_exprs = [] of LogicalExpr
        agg_by_key = {} of String => String # expr.to_s -> output column name in Plan::Aggregate

        collect_aggs = ->(e : SqlExpr) do
          extract_aggregates(e, in_schema, scope, agg_exprs, agg_by_key)
        end

        sel.projection.each do |item|
          collect_aggs.call(item.expr) if item.is_a?(ExprItem)
        end
        if hav = sel.having
          collect_aggs.call(hav)
        end

        agg_plan : LogicalPlan = Plan::Aggregate.new(input, group_exprs, agg_exprs, window_spec, emit_mode)

        if hav = sel.having
          agg_plan = apply_having(agg_plan, scope, hav) do |expr, schema|
            plan_post_agg_expr(expr, in_schema, schema, scope, group_names, agg_by_key, select_aliases)
          end
        end

        # Support window functions evaluated over aggregated groups (SQL order: GROUP BY -> HAVING -> WINDOW -> SELECT)
        win_by_key : Hash(String, String)? = nil
        if sel.projection.any? { |item| item.is_a?(ExprItem) && contains_window?(item.expr) }
          win_exprs = [] of LogicalExpr
          wmap = {} of String => String
          agg_schema = agg_plan.schema
          sel.projection.each do |item|
            if item.is_a?(ExprItem)
              extract_windows_post_agg(item.expr, in_schema, agg_schema, scope, group_names, agg_by_key, select_aliases, win_exprs, wmap)
            end
          end
          agg_plan = Plan::Window.new(agg_plan, win_exprs) unless win_exprs.empty?
          win_by_key = wmap
        end

        proj_exprs = [] of LogicalExpr
        sel.projection.each do |item|
          case item
          when WildcardItem
            agg_plan.schema.fields.each { |f| proj_exprs << ColumnExpr.new(f.name) }
          when ExprItem
            e = plan_post_agg_expr(item.expr, in_schema, agg_plan.schema, scope, group_names, agg_by_key, nil, nil, nil, win_by_key)
            proj_exprs << (item.alias_name ? e.alias(item.alias_name.not_nil!) : e)
          end
        end

        Plan::Projection.new(agg_plan, proj_exprs)
      end

      # Filters `agg_plan` by the `HAVING` predicate, first joining in the value of
      # any scalar subquery it contains. The block plans the rewritten predicate.
      private def apply_having(
        agg_plan : LogicalPlan,
        scope : RelationScope,
        having : SqlExpr,
        & : SqlExpr, Arrow::Schema -> LogicalExpr
      ) : LogicalPlan
        unless contains_scalar_subquery?(having)
          return Plan::Filter.new(agg_plan, yield(having, agg_plan.schema))
        end
        rewritten, joined = rewrite_scalar_subqueries(having, agg_plan, scope)
        filtered = Plan::Filter.new(joined, yield(rewritten, joined.schema))
        Plan::Projection.new(filtered, agg_plan.schema.fields.map { |f| ColumnExpr.new(f.name).as(LogicalExpr) })
      end

      # Expands `GROUP BY` items containing `GROUPING SETS`, `ROLLUP`, or `CUBE`
      # into the Cartesian product of concrete grouping-expression sets.
      private def expand_grouping_sets(group_by : Array(SqlExpr)) : Array(Array(SqlExpr))
        # Cartesian product across each element in GROUP BY
        sets : Array(Array(SqlExpr)) = [[] of SqlExpr]
        group_by.each do |item|
          item_sets : Array(Array(SqlExpr)) = if item.is_a?(SqlGroupingSets)
            case item.kind
            when .grouping_sets?
              item.sets
            when .rollup?
              # ROLLUP(a, b, c) -> [a, b, c], [a, b], [a], []
              elems = item.sets
              out = Array(Array(SqlExpr)).new(elems.size + 1)
              elems.size.downto(0) do |k|
                combined = [] of SqlExpr
                k.times { |i| elems[i].each { |e| combined << e } }
                out << combined
              end
              out
            when .cube?
              # CUBE(a, b) -> [a, b], [a], [b], []
              elems = item.sets
              n = elems.size
              raise UnsupportedError.new("CUBE with > 12 dimensions is not supported") if n > 12
              out = Array(Array(SqlExpr)).new(1 << n)
              ((1 << n) - 1).downto(0) do |mask|
                combined = [] of SqlExpr
                n.times do |i|
                  if ((mask >> (n - 1 - i)) & 1) == 1
                    elems[i].each { |e| combined << e }
                  end
                end
                out << combined
              end
              out
            else
              raise UnsupportedError.new("Unsupported grouping sets kind #{item.kind}")
            end
          else
            [[item] of SqlExpr]
          end

          next_sets = [] of Array(SqlExpr)
          sets.each do |prefix|
            item_sets.each do |suffix|
              next_sets << (prefix + suffix)
            end
          end
          sets = next_sets
        end
        sets
      end

      # Lowers a `GROUPING SETS` / `ROLLUP` / `CUBE` query into a `UNION ALL` of
      # individual `Plan::Aggregate` branches with `NULL` placeholders for inactive
      # grouping columns and evaluated `GROUPING(...)` bitmasks.
      private def plan_grouping_sets_select(
        input : LogicalPlan,
        scope : RelationScope,
        sel : Select,
        window_spec : WindowSpec?,
        emit_mode : EmitMode?,
      ) : LogicalPlan
        in_schema = input.schema
        expanded_sets = expand_grouping_sets(sel.group_by)
        raise SchemaError.new("GROUPING SETS expanded to empty set list") if expanded_sets.empty?

        # Map all unique grouping expressions across all sets to their LogicalExpr & data type
        all_group_types = {} of String => Arrow::DataType
        expanded_sets.each do |gs|
          gs.each do |g|
            le = plan_expr(g, in_schema, scope)
            all_group_types[le.to_s] ||= le.data_type(in_schema)
          end
        end

        branches = [] of LogicalPlan
        expanded_sets.each do |gs|
          active_keys = Set(String).new
          gs.each do |g|
            le = plan_expr(g, in_schema, scope)
            active_keys.add(le.to_s)
          end

          group_exprs = [] of LogicalExpr
          group_names = {} of String => String
          used_cols = Set(String).new
          gs.each do |g|
            planned = plan_expr(g, in_schema, scope)
            if planned.is_a?(ColumnExpr)
              out_col = planned.name
              unless used_cols.includes?(out_col)
                used_cols.add(out_col)
                group_exprs << planned
              end
              group_names[planned.to_s] = out_col
            else
              out_col = "__grp_#{group_exprs.size}"
              while used_cols.includes?(out_col)
                out_col = "__grp_#{group_exprs.size}_#{used_cols.size}"
              end
              used_cols.add(out_col)
              aliased = planned.alias(out_col)
              group_exprs << aliased
              group_names[planned.to_s] = out_col
              group_names[aliased.to_s] = out_col
            end
          end

          agg_exprs = [] of LogicalExpr
          agg_by_key = {} of String => String
          sel.projection.each do |item|
            extract_aggregates(item.expr, in_schema, scope, agg_exprs, agg_by_key) if item.is_a?(ExprItem)
          end
          if hav = sel.having
            extract_aggregates(hav, in_schema, scope, agg_exprs, agg_by_key)
          end

          agg_plan : LogicalPlan = Plan::Aggregate.new(input, group_exprs, agg_exprs, window_spec, emit_mode)

          if hav = sel.having
            agg_plan = apply_having(agg_plan, scope, hav) do |expr, schema|
              plan_post_agg_expr(expr, in_schema, schema, scope, group_names, agg_by_key, nil, active_keys, all_group_types)
            end
          end

          proj_exprs = [] of LogicalExpr
          sel.projection.each_with_index do |item, idx|
            case item
            when WildcardItem
              agg_plan.schema.fields.each { |f| proj_exprs << ColumnExpr.new(f.name) }
            when ExprItem
              e = plan_post_agg_expr(item.expr, in_schema, agg_plan.schema, scope, group_names, agg_by_key, nil, active_keys, all_group_types)
              out_name = item.alias_name || default_grouping_item_name(item.expr, in_schema, scope, idx)
              proj_exprs << e.alias(out_name)
            end
          end
          branches << Plan::Projection.new(agg_plan, proj_exprs)
        end

        acc = branches[0]
        (1...branches.size).each do |i|
          acc = Plan::SetOp.new(acc, branches[i], SetOpKind::Union, all: true)
        end
        acc
      end

      # Derives a stable output column name for an unaliased projection item
      # across `GROUPING SETS` branches.
      private def default_grouping_item_name(expr : SqlExpr, schema : Arrow::Schema, scope : RelationScope, idx : Int32) : String
        case expr
        when SqlIdent
          expr.parts.last
        else
          begin
            plan_expr(expr, schema, scope).output_name
          rescue
            "col_#{idx}"
          end
        end
      end

      # Walks `expr` to collect all distinct aggregate function calls into
      # `agg_exprs`, recording their synthetic output column names in `agg_by_key`.
      private def extract_aggregates(
        expr : SqlExpr,
        schema : Arrow::Schema,
        scope : RelationScope,
        agg_exprs : Array(LogicalExpr),
        agg_by_key : Hash(String, String),
      ) : Nil
        case expr
        when SqlFunction
          if over = expr.over
            expr.args.each { |a| extract_aggregates(a, schema, scope, agg_exprs, agg_by_key) }
            over.partition_by.each { |p| extract_aggregates(p, schema, scope, agg_exprs, agg_by_key) }
            over.order_by.each { |ob| extract_aggregates(ob.expr, schema, scope, agg_exprs, agg_by_key) }
          elsif agg = try_build_aggregate(expr, schema, scope)
            key = agg.to_s
            unless agg_by_key.has_key?(key)
              col_name = "__agg_#{agg_exprs.size}"
              agg_by_key[key] = col_name
              agg_exprs << agg.alias(col_name)
            end
          else
            expr.args.each { |a| extract_aggregates(a, schema, scope, agg_exprs, agg_by_key) }
          end
        when SqlBinary
          extract_aggregates(expr.left, schema, scope, agg_exprs, agg_by_key)
          extract_aggregates(expr.right, schema, scope, agg_exprs, agg_by_key)
        when SqlExtendedBinary
          extract_aggregates(expr.left, schema, scope, agg_exprs, agg_by_key)
          extract_aggregates(expr.right, schema, scope, agg_exprs, agg_by_key)
        when SqlUnary
          extract_aggregates(expr.expr, schema, scope, agg_exprs, agg_by_key)
        when SqlCast
          extract_aggregates(expr.expr, schema, scope, agg_exprs, agg_by_key)
        when SqlIsNull
          extract_aggregates(expr.expr, schema, scope, agg_exprs, agg_by_key)
        when SqlIsBool
          extract_aggregates(expr.expr, schema, scope, agg_exprs, agg_by_key)
        when SqlArrayLiteral
          expr.elements.each { |e| extract_aggregates(e, schema, scope, agg_exprs, agg_by_key) }
        when SqlSubscript
          extract_aggregates(expr.expr, schema, scope, agg_exprs, agg_by_key)
          extract_aggregates(expr.index, schema, scope, agg_exprs, agg_by_key)
        when SqlLike
          extract_aggregates(expr.expr, schema, scope, agg_exprs, agg_by_key)
          extract_aggregates(expr.pattern, schema, scope, agg_exprs, agg_by_key)
        when SqlInList
          extract_aggregates(expr.expr, schema, scope, agg_exprs, agg_by_key)
          expr.list.each { |e| extract_aggregates(e, schema, scope, agg_exprs, agg_by_key) }
        when SqlBetween
          extract_aggregates(expr.expr, schema, scope, agg_exprs, agg_by_key)
          extract_aggregates(expr.low, schema, scope, agg_exprs, agg_by_key)
          extract_aggregates(expr.high, schema, scope, agg_exprs, agg_by_key)
        when SqlCase
          expr.branches.each do |c, v|
            extract_aggregates(c, schema, scope, agg_exprs, agg_by_key)
            extract_aggregates(v, schema, scope, agg_exprs, agg_by_key)
          end
          if e = expr.else_expr
            extract_aggregates(e, schema, scope, agg_exprs, agg_by_key)
          end
        end
      end

      # Walks `expr` to collect window functions evaluated over aggregated groups
      # into `win_exprs`, recording their synthetic output column names in `win_by_key`.
      private def extract_windows_post_agg(
        expr : SqlExpr,
        in_schema : Arrow::Schema,
        agg_schema : Arrow::Schema,
        scope : RelationScope,
        group_names : Hash(String, String),
        agg_by_key : Hash(String, String),
        select_aliases : Hash(String, SqlExpr)?,
        win_exprs : Array(LogicalExpr),
        win_by_key : Hash(String, String),
      ) : Nil
        case expr
        when SqlFunction
          if over = expr.over
            w = build_window_expr_post_agg(expr, over, in_schema, agg_schema, scope, group_names, agg_by_key, select_aliases)
            key = w.to_s
            unless win_by_key.has_key?(key)
              col_name = "__win_#{win_exprs.size}"
              win_by_key[key] = col_name
              win_exprs << w.alias(col_name)
            end
          else
            expr.args.each { |a| extract_windows_post_agg(a, in_schema, agg_schema, scope, group_names, agg_by_key, select_aliases, win_exprs, win_by_key) }
          end
        when SqlBinary
          extract_windows_post_agg(expr.left, in_schema, agg_schema, scope, group_names, agg_by_key, select_aliases, win_exprs, win_by_key)
          extract_windows_post_agg(expr.right, in_schema, agg_schema, scope, group_names, agg_by_key, select_aliases, win_exprs, win_by_key)
        when SqlExtendedBinary
          extract_windows_post_agg(expr.left, in_schema, agg_schema, scope, group_names, agg_by_key, select_aliases, win_exprs, win_by_key)
          extract_windows_post_agg(expr.right, in_schema, agg_schema, scope, group_names, agg_by_key, select_aliases, win_exprs, win_by_key)
        when SqlUnary  then extract_windows_post_agg(expr.expr, in_schema, agg_schema, scope, group_names, agg_by_key, select_aliases, win_exprs, win_by_key)
        when SqlCast   then extract_windows_post_agg(expr.expr, in_schema, agg_schema, scope, group_names, agg_by_key, select_aliases, win_exprs, win_by_key)
        when SqlIsNull then extract_windows_post_agg(expr.expr, in_schema, agg_schema, scope, group_names, agg_by_key, select_aliases, win_exprs, win_by_key)
        when SqlIsBool then extract_windows_post_agg(expr.expr, in_schema, agg_schema, scope, group_names, agg_by_key, select_aliases, win_exprs, win_by_key)
        when SqlBetween
          extract_windows_post_agg(expr.expr, in_schema, agg_schema, scope, group_names, agg_by_key, select_aliases, win_exprs, win_by_key)
          extract_windows_post_agg(expr.low, in_schema, agg_schema, scope, group_names, agg_by_key, select_aliases, win_exprs, win_by_key)
          extract_windows_post_agg(expr.high, in_schema, agg_schema, scope, group_names, agg_by_key, select_aliases, win_exprs, win_by_key)
        when SqlCase
          expr.branches.each do |c, v|
            extract_windows_post_agg(c, in_schema, agg_schema, scope, group_names, agg_by_key, select_aliases, win_exprs, win_by_key)
            extract_windows_post_agg(v, in_schema, agg_schema, scope, group_names, agg_by_key, select_aliases, win_exprs, win_by_key)
          end
          if e = expr.else_expr
            extract_windows_post_agg(e, in_schema, agg_schema, scope, group_names, agg_by_key, select_aliases, win_exprs, win_by_key)
          end
        end
      end

      # Builds a `WindowExpr` whose arguments, `PARTITION BY`, and `ORDER BY`
      # expressions are resolved in the post-aggregation schema.
      private def build_window_expr_post_agg(
        fn : SqlFunction,
        over : SqlWindowSpec,
        in_schema : Arrow::Schema,
        agg_schema : Arrow::Schema,
        scope : RelationScope,
        group_names : Hash(String, String),
        agg_by_key : Hash(String, String),
        select_aliases : Hash(String, SqlExpr)?,
      ) : WindowExpr
        wfunc, udwf = resolve_window_func(fn)
        args = fn.args.map { |a| plan_post_agg_expr(a, in_schema, agg_schema, scope, group_names, agg_by_key, select_aliases).as(LogicalExpr) }
        parts = over.partition_by.map { |p| plan_post_agg_expr(p, in_schema, agg_schema, scope, group_names, agg_by_key, select_aliases).as(LogicalExpr) }
        orders = over.order_by.map do |ob|
          SortExpr.new(plan_post_agg_expr(ob.expr, in_schema, agg_schema, scope, group_names, agg_by_key, select_aliases), asc: ob.asc?, nulls_first: ob.nulls_first?)
        end
        WindowExpr.new(wfunc, args, parts, orders, frame: over.frame, udwf: udwf)
      end

      # Resolves a SQL window function name to its built-in `WindowFunc` enum
      # variant or a session-registered `WindowUDF`.
      private def resolve_window_func(fn : SqlFunction) : {WindowFunc, WindowUDF?}
        udwf : WindowUDF? = nil
        wfunc = case fn.name.upcase
                when "ROW_NUMBER"   then WindowFunc::RowNumber
                when "RANK"         then WindowFunc::Rank
                when "DENSE_RANK"   then WindowFunc::DenseRank
                when "NTILE"        then WindowFunc::Ntile
                when "PERCENT_RANK" then WindowFunc::PercentRank
                when "CUME_DIST"    then WindowFunc::CumeDist
                when "LAG"          then WindowFunc::Lag
                when "LEAD"         then WindowFunc::Lead
                when "SUM"          then WindowFunc::Sum
                when "AVG"          then WindowFunc::Avg
                when "MIN"          then WindowFunc::Min
                when "MAX"          then WindowFunc::Max
                when "COUNT"        then fn.wildcard? ? WindowFunc::CountAll : WindowFunc::Count
                when "FIRST_VALUE"  then WindowFunc::FirstValue
                when "LAST_VALUE"   then WindowFunc::LastValue
                when "NTH_VALUE"    then WindowFunc::NthValue
                else
                  if custom = @session.udwf?(fn.name)
                    udwf = custom
                    WindowFunc::Udf
                  else
                    raise UnsupportedError.new("Unsupported window function #{fn.name.inspect}")
                  end
                end
        {wfunc, udwf}
      end

      # Plans an expression in the post-aggregation scope (`SELECT` / `HAVING`),
      # substituting group keys, extracted aggregates, `GROUPING(...)` bitmasks,
      # post-aggregate window columns, and `NULL`s for inactive grouping sets.
      private def plan_post_agg_expr(
        expr : SqlExpr,
        in_schema : Arrow::Schema,
        agg_schema : Arrow::Schema,
        scope : RelationScope,
        group_names : Hash(String, String),
        agg_by_key : Hash(String, String),
        select_aliases : Hash(String, SqlExpr)? = nil,
        active_grouping_keys : Set(String)? = nil,
        all_group_types : Hash(String, Arrow::DataType)? = nil,
        win_by_key : Hash(String, String)? = nil,
      ) : LogicalExpr
        # If the whole non-aggregate expression matches a GROUP BY expression (e.g. COALESCE(...), CASE ... END),
        # substitute the aggregated group key column directly instead of requiring inner columns individually.
        unless expr.is_a?(SqlIdent) || expr.is_a?(SqlLiteral) || contains_aggregate?(expr) || contains_window?(expr)
          begin
            planned_full = plan_expr(expr, in_schema, scope)
            if gname = group_names[planned_full.to_s]?
              return ColumnExpr.new(gname)
            elsif (agt = all_group_types) && (dt = agt[planned_full.to_s]?) &&
                  (ak = active_grouping_keys) && !ak.includes?(planned_full.to_s)
              return LiteralExpr.new(ScalarValue.null(dt))
            end
          rescue
          end
        end

        case expr
        when SqlFunction
          if (over = expr.over) && (wmap = win_by_key)
            w = build_window_expr_post_agg(expr, over, in_schema, agg_schema, scope, group_names, agg_by_key, select_aliases)
            return ColumnExpr.new(wmap[w.to_s])
          end
          if expr.name.upcase == "GROUPING"
            raise ParseError.new("GROUPING() expects at least 1 argument", Span.new(1, 1, 0)) if expr.args.empty?
            mask = 0_i64
            expr.args.each do |arg|
              le = plan_expr(arg, in_schema, scope)
              bit = if ak = active_grouping_keys
                      ak.includes?(le.to_s) ? 0_i64 : 1_i64
                    else
                      group_names.has_key?(le.to_s) ? 0_i64 : 1_i64
                    end
              mask = (mask << 1) | bit
            end
            return LiteralExpr.new(ScalarValue.from(mask))
          end
          if agg = try_build_aggregate(expr, in_schema, scope)
            col_name = agg_by_key[agg.to_s]
            return ColumnExpr.new(col_name)
          end
          args = Array(LogicalExpr).new(expr.args.size)
          expr.args.each { |a| args << plan_post_agg_expr(a, in_schema, agg_schema, scope, group_names, agg_by_key, select_aliases, active_grouping_keys, all_group_types, win_by_key).as(LogicalExpr) }
          plan_scalar_function(expr.name, args)
        when SqlIdent
          if expr.parts.size == 1 && (expr.parts[0] == "window_start" || expr.parts[0] == "window_end")
            return ColumnExpr.new(expr.parts[0])
          end
          if expr.parts.size == 1 && expr.parts[0].starts_with?(SCALAR_SUBQUERY_COLUMN) && agg_schema.index_of?(expr.parts[0])
            return ColumnExpr.new(expr.parts[0])
          end
          if expr.parts.size == 1 && (aliases = select_aliases)
            ident_name = expr.parts[0]
            if !in_schema.index_of?(ident_name) && (aliased_sql = aliases[ident_name]?)
              return plan_post_agg_expr(aliased_sql, in_schema, agg_schema, scope, group_names, agg_by_key, nil, active_grouping_keys, all_group_types)
            end
          end
          resolved = plan_ident(expr, in_schema, scope)
          if gname = group_names[resolved.to_s]?
            ColumnExpr.new(gname)
          elsif (agt = all_group_types) && (dt = agt[resolved.to_s]?) &&
                (ak = active_grouping_keys) && !ak.includes?(resolved.to_s)
            LiteralExpr.new(ScalarValue.null(dt))
          elsif resolved.is_a?(ColumnExpr) && agg_schema.index_of?(resolved.name)
            ColumnExpr.new(resolved.name)
          elsif expr.parts.size == 1 && (aliases = select_aliases) && (aliased_sql = aliases[expr.parts[0]]?)
            plan_post_agg_expr(aliased_sql, in_schema, agg_schema, scope, group_names, agg_by_key, nil, active_grouping_keys, all_group_types)
          else
            raise SchemaError.new("Column #{resolved.output_name.inspect} must appear in GROUP BY or an aggregate function")
          end
        when SqlLiteral
          LiteralExpr.new(ScalarValue.from(expr.value))
        when SqlInterval
          LiteralExpr.new(ScalarValue.interval(map_interval(expr)))
        when SqlBinary
          l = plan_post_agg_expr(expr.left, in_schema, agg_schema, scope, group_names, agg_by_key, select_aliases, active_grouping_keys, all_group_types, win_by_key)
          r = plan_post_agg_expr(expr.right, in_schema, agg_schema, scope, group_names, agg_by_key, select_aliases, active_grouping_keys, all_group_types, win_by_key)
          BinaryExpr.new(l, map_binary_op(expr.op), r)
        when SqlExtendedBinary
          l = plan_post_agg_expr(expr.left, in_schema, agg_schema, scope, group_names, agg_by_key, select_aliases, active_grouping_keys, all_group_types, win_by_key)
          r = plan_post_agg_expr(expr.right, in_schema, agg_schema, scope, group_names, agg_by_key, select_aliases, active_grouping_keys, all_group_types, win_by_key)
          ExtendedBinaryExpr.new(l, map_extended_op(expr.op), r)
        when SqlUnary
          inner = plan_post_agg_expr(expr.expr, in_schema, agg_schema, scope, group_names, agg_by_key, select_aliases, active_grouping_keys, all_group_types, win_by_key)
          expr.op.not? ? NotExpr.new(inner) : BinaryExpr.new(LiteralExpr.new(ScalarValue.from(0_i64)), BinaryOp::Sub, inner)
        when SqlCast
          inner = plan_post_agg_expr(expr.expr, in_schema, agg_schema, scope, group_names, agg_by_key, select_aliases, active_grouping_keys, all_group_types, win_by_key)
          CastExpr.new(inner, map_data_type(expr.data_type))
        when SqlIsNull
          inner = plan_post_agg_expr(expr.expr, in_schema, agg_schema, scope, group_names, agg_by_key, select_aliases, active_grouping_keys, all_group_types, win_by_key)
          IsNullExpr.new(inner, expr.negated?)
        when SqlIsBool
          inner = plan_post_agg_expr(expr.expr, in_schema, agg_schema, scope, group_names, agg_by_key, select_aliases, active_grouping_keys, all_group_types, win_by_key)
          IsBoolExpr.new(inner, expected: expr.expected?, negated: expr.negated?)
        when SqlArrayLiteral
          elems = expr.elements.map { |it| plan_post_agg_expr(it, in_schema, agg_schema, scope, group_names, agg_by_key, select_aliases, active_grouping_keys, all_group_types, win_by_key).as(LogicalExpr) }
          ArrayLiteralExpr.new(elems)
        when SqlSubscript
          base = plan_post_agg_expr(expr.expr, in_schema, agg_schema, scope, group_names, agg_by_key, select_aliases, active_grouping_keys, all_group_types, win_by_key)
          idx = plan_post_agg_expr(expr.index, in_schema, agg_schema, scope, group_names, agg_by_key, select_aliases, active_grouping_keys, all_group_types, win_by_key)
          SubscriptExpr.new(base, idx)
        when SqlLike
          e = plan_post_agg_expr(expr.expr, in_schema, agg_schema, scope, group_names, agg_by_key, select_aliases, active_grouping_keys, all_group_types, win_by_key)
          p = plan_post_agg_expr(expr.pattern, in_schema, agg_schema, scope, group_names, agg_by_key, select_aliases, active_grouping_keys, all_group_types, win_by_key)
          LikeExpr.new(e, p, expr.case_insensitive?, expr.negated?, expr.escape)
        when SqlInList
          e = plan_post_agg_expr(expr.expr, in_schema, agg_schema, scope, group_names, agg_by_key, select_aliases, active_grouping_keys, all_group_types, win_by_key)
          list = expr.list.map { |it| plan_post_agg_expr(it, in_schema, agg_schema, scope, group_names, agg_by_key, select_aliases, active_grouping_keys, all_group_types, win_by_key).as(LogicalExpr) }
          InListExpr.new(e, list, expr.negated?)
        when SqlBetween
          val = plan_post_agg_expr(expr.expr, in_schema, agg_schema, scope, group_names, agg_by_key, select_aliases, active_grouping_keys, all_group_types, win_by_key)
          lo = plan_post_agg_expr(expr.low, in_schema, agg_schema, scope, group_names, agg_by_key, select_aliases, active_grouping_keys, all_group_types, win_by_key)
          hi = plan_post_agg_expr(expr.high, in_schema, agg_schema, scope, group_names, agg_by_key, select_aliases, active_grouping_keys, all_group_types, win_by_key)
          between = val.gte(lo).and(val.lte(hi))
          expr.negated? ? between.not : between
        when SqlCase
          branches = Array({LogicalExpr, LogicalExpr}).new(expr.branches.size)
          expr.branches.each do |c, v|
            branches << {
              plan_post_agg_expr(c, in_schema, agg_schema, scope, group_names, agg_by_key, select_aliases, active_grouping_keys, all_group_types, win_by_key).as(LogicalExpr),
              plan_post_agg_expr(v, in_schema, agg_schema, scope, group_names, agg_by_key, select_aliases, active_grouping_keys, all_group_types, win_by_key).as(LogicalExpr),
            }
          end
          else_e = expr.else_expr.try { |e| plan_post_agg_expr(e, in_schema, agg_schema, scope, group_names, agg_by_key, select_aliases, active_grouping_keys, all_group_types, win_by_key) }
          CaseExpr.new(branches, else_e)
        else
          raise UnsupportedError.new("Unsupported post-aggregate SQL expression #{expr.class}")
        end
      end

      # Expands `SELECT` items (wildcards, qualified wildcards, and expressions
      # with optional aliases) into a list of `LogicalExpr` projections.
      private def build_projection_list(
        items : Array(SelectItem),
        schema : Arrow::Schema,
        scope : RelationScope,
      ) : Array(LogicalExpr)
        out = [] of LogicalExpr
        items.each do |item|
          case item
          when WildcardItem
            if qual = item.qualifier
              scope.columns_for_alias(qual).each { |c| out << ColumnExpr.new(c) }
            else
              schema.fields.each { |f| out << ColumnExpr.new(f.name) }
            end
          when ExprItem
            e = plan_expr(item.expr, schema, scope)
            out << (item.alias_name ? e.alias(item.alias_name.not_nil!) : e)
          end
        end
        out
      end

      # Maps a `SqlParser::SqlExtendedOp` (modulo, string concat, bitwise, shift,
      # `IS [NOT] DISTINCT FROM`) to an `ExtendedBinaryOp`.
      private def map_extended_op(op : SqlExtendedOp) : ExtendedBinaryOp
        case op
        when .mod?                  then ExtendedBinaryOp::Mod
        when .concat?               then ExtendedBinaryOp::Concat
        when .bit_and?              then ExtendedBinaryOp::BitAnd
        when .bit_or?               then ExtendedBinaryOp::BitOr
        when .bit_xor?              then ExtendedBinaryOp::BitXor
        when .shift_left?           then ExtendedBinaryOp::ShiftLeft
        when .shift_right?          then ExtendedBinaryOp::ShiftRight
        when .is_distinct_from?     then ExtendedBinaryOp::IsDistinctFrom
        when .is_not_distinct_from? then ExtendedBinaryOp::IsNotDistinctFrom
        else
          raise UnsupportedError.new("Unsupported extended operator #{op}")
        end
      end

      # Translates a `SqlParser::SqlExpr` AST node into a `LogicalExpr` resolved
      # against `schema` and `scope`.
      private def plan_expr(
        expr : SqlExpr,
        schema : Arrow::Schema,
        scope : RelationScope,
      ) : LogicalExpr
        case expr
        when SqlIdent
          plan_ident(expr, schema, scope)
        when SqlLiteral
          LiteralExpr.new(ScalarValue.from(expr.value))
        when SqlInterval
          LiteralExpr.new(ScalarValue.interval(map_interval(expr)))
        when SqlUnary
          inner = plan_expr(expr.expr, schema, scope)
          if expr.op.not?
            NotExpr.new(inner)
          else
            BinaryExpr.new(LiteralExpr.new(ScalarValue.from(0_i64)), BinaryOp::Sub, inner)
          end
        when SqlBinary
          BinaryExpr.new(plan_expr(expr.left, schema, scope), map_binary_op(expr.op), plan_expr(expr.right, schema, scope))
        when SqlExtendedBinary
          ExtendedBinaryExpr.new(plan_expr(expr.left, schema, scope), map_extended_op(expr.op), plan_expr(expr.right, schema, scope))
        when SqlIsNull
          IsNullExpr.new(plan_expr(expr.expr, schema, scope), expr.negated?)
        when SqlIsBool
          IsBoolExpr.new(plan_expr(expr.expr, schema, scope), expected: expr.expected?, negated: expr.negated?)
        when SqlArrayLiteral
          elems = expr.elements.map { |it| plan_expr(it, schema, scope).as(LogicalExpr) }
          ArrayLiteralExpr.new(elems)
        when SqlSubscript
          SubscriptExpr.new(plan_expr(expr.expr, schema, scope), plan_expr(expr.index, schema, scope))
        when SqlLike
          LikeExpr.new(plan_expr(expr.expr, schema, scope), plan_expr(expr.pattern, schema, scope), expr.case_insensitive?, expr.negated?, expr.escape)
        when SqlInList
          list = expr.list.map { |it| plan_expr(it, schema, scope).as(LogicalExpr) }
          InListExpr.new(plan_expr(expr.expr, schema, scope), list, expr.negated?)
        when SqlBetween
          val = plan_expr(expr.expr, schema, scope)
          lo = plan_expr(expr.low, schema, scope)
          hi = plan_expr(expr.high, schema, scope)
          between = val.gte(lo).and(val.lte(hi))
          expr.negated? ? between.not : between
        when SqlCast
          CastExpr.new(plan_expr(expr.expr, schema, scope), map_data_type(expr.data_type))
        when SqlCase
          branches = Array({LogicalExpr, LogicalExpr}).new(expr.branches.size)
          expr.branches.each do |c, v|
            branches << {plan_expr(c, schema, scope).as(LogicalExpr), plan_expr(v, schema, scope).as(LogicalExpr)}
          end
          else_e = expr.else_expr.try { |e| plan_expr(e, schema, scope) }
          CaseExpr.new(branches, else_e)
        when SqlParser::SqlTrim
          fn_name = case expr.trim_where
                    when SqlParser::TrimWhere::Leading  then "ltrim"
                    when SqlParser::TrimWhere::Trailing then "rtrim"
                    else                                     "trim"
                    end
          trim_args = [plan_expr(expr.expr, schema, scope).as(LogicalExpr)]
          if what = expr.trim_what
            trim_args << plan_expr(what, schema, scope).as(LogicalExpr)
          end
          plan_scalar_function(fn_name, trim_args)
        when SqlParser::SqlSubstring
          sub_args = [plan_expr(expr.expr, schema, scope).as(LogicalExpr)]
          if from_e = expr.from_expr
            sub_args << plan_expr(from_e, schema, scope).as(LogicalExpr)
          elsif expr.for_expr
            sub_args << LiteralExpr.new(ScalarValue.new(Arrow::DataType.int64, 1_i64)).as(LogicalExpr)
          end
          if for_e = expr.for_expr
            sub_args << plan_expr(for_e, schema, scope).as(LogicalExpr)
          end
          plan_scalar_function("substring", sub_args)
        when SqlFunction
          if agg = try_build_aggregate(expr, schema, scope)
            return agg
          end
          udf_args = Array(LogicalExpr).new(expr.args.size)
          expr.args.each { |a| udf_args << plan_expr(a, schema, scope).as(LogicalExpr) }
          plan_scalar_function(expr.name, udf_args)
        else
          raise UnsupportedError.new("Unsupported SQL expression #{expr.class}")
        end
      end

      # Resolves a 1- or multi-part `SqlIdent` against `scope`, `schema` (including
      # `Struct` field traversal via `GetFieldExpr`), and any session-level
      # compound identifier resolver.
      private def plan_ident(
        ident : SqlIdent,
        schema : Arrow::Schema,
        scope : RelationScope,
      ) : LogicalExpr
        if ident.parts.size == 1
          name = ident.parts[0]
          pinned = scope.columns[name]? || scope.columns[norm_name(name, ident.quoted_at?(0))]?
          col = pinned || lookup_schema_column(schema, name, ident.quoted_at?(0))
          unless col
            schema.index_of(ident.parts[0]) # raise canonical SchemaError
          end
          ColumnExpr.new(col.not_nil!)
        elsif ident.parts.size >= 2
          p0 = ident.parts[0]
          p0_norm = norm_name(p0, ident.quoted_at?(0))
          # 1. Check if p0 is a known table alias in scope
          if tbl_map = (scope.aliases[p0]? || scope.aliases[p0_norm]?)
            p1 = ident.parts[1]
            p1_norm = norm_name(p1, ident.quoted_at?(1))
            resolved_col = tbl_map[p1]? || tbl_map[p1_norm]?
            if resolved_col.nil? && @session.config.enable_ident_normalization? && !ident.quoted_at?(1)
              tbl_map.each { |k, v| resolved_col = v if k.downcase == p1_norm }
            end
            if resolved_col.nil? && ident.parts.size >= 3
              rest_dot = ident.parts[1..].join(".")
              if col = tbl_map[rest_dot]?
                return ColumnExpr.new(col)
              end
              if resolver = @session.compound_ident_resolver
                if custom = resolver.call(ident.parts[1..], schema)
                  return custom
                end
              end
            end
            resolved_col ||= raise SchemaError.new("Column #{p1.inspect} not found in #{p0.inspect}")
            acc : LogicalExpr = ColumnExpr.new(resolved_col)
            (2...ident.parts.size).each do |i|
              acc = GetFieldExpr.new(acc, norm_name(ident.parts[i], ident.quoted_at?(i)))
            end
            return acc
          end

          # 2. Otherwise check if p0 is a Struct column in schema (`s.field` / `s.nested.field`)
          if struct_col = lookup_schema_column(schema, p0, ident.quoted_at?(0))
            if schema[schema.index_of(struct_col)].data_type.kind.struct?
              acc2 : LogicalExpr = ColumnExpr.new(struct_col)
              (1...ident.parts.size).each do |i|
                acc2 = GetFieldExpr.new(acc2, norm_name(ident.parts[i], ident.quoted_at?(i)))
              end
              return acc2
            end
          end

          # 3. Optional session-level compound identifier resolver (e.g. dotted OTel attributes)
          if resolver = @session.compound_ident_resolver
            if custom = resolver.call(ident.parts, schema)
              return custom
            end
          end

          if ident.parts.size == 2
            resolved = scope.resolve_qualified(p0, ident.parts[1])
            ColumnExpr.new(resolved)
          else
            raise SchemaError.new("Unsupported multi-part column reference #{ident.parts.join('.')}")
          end
        else
          raise SchemaError.new("Empty identifier")
        end
      end

      # Returns `true` if `expr` contains any aggregate function call outside of
      # a window `OVER (...)` specification (or nested inside one).
      private def contains_aggregate?(expr : SqlExpr) : Bool
        case expr
        when SqlFunction
          if over = expr.over
            return expr.args.any? { |a| contains_aggregate?(a) } ||
              over.partition_by.any? { |p| contains_aggregate?(p) } ||
              over.order_by.any? { |ob| contains_aggregate?(ob.expr) }
          end
          return true if aggregate_name?(expr.name)
          expr.args.any? { |a| contains_aggregate?(a) }
        when SqlBinary         then contains_aggregate?(expr.left) || contains_aggregate?(expr.right)
        when SqlExtendedBinary then contains_aggregate?(expr.left) || contains_aggregate?(expr.right)
        when SqlUnary          then contains_aggregate?(expr.expr)
        when SqlCast           then contains_aggregate?(expr.expr)
        when SqlIsNull         then contains_aggregate?(expr.expr)
        when SqlIsBool         then contains_aggregate?(expr.expr)
        when SqlArrayLiteral   then expr.elements.any? { |e| contains_aggregate?(e) }
        when SqlSubscript      then contains_aggregate?(expr.expr) || contains_aggregate?(expr.index)
        when SqlLike           then contains_aggregate?(expr.expr) || contains_aggregate?(expr.pattern)
        when SqlInList         then contains_aggregate?(expr.expr) || expr.list.any? { |e| contains_aggregate?(e) }
        when SqlBetween        then contains_aggregate?(expr.expr) || contains_aggregate?(expr.low) || contains_aggregate?(expr.high)
        when SqlCase
          expr.branches.any? { |c, v| contains_aggregate?(c) || contains_aggregate?(v) } ||
            (expr.else_expr ? contains_aggregate?(expr.else_expr.not_nil!) : false)
        else
          false
        end
      end

      # Returns `true` if `expr` contains any window function call (`OVER (...)`).
      private def contains_window?(expr : SqlExpr) : Bool
        case expr
        when SqlFunction
          return true unless expr.over.nil?
          expr.args.any? { |a| contains_window?(a) }
        when SqlBinary         then contains_window?(expr.left) || contains_window?(expr.right)
        when SqlExtendedBinary then contains_window?(expr.left) || contains_window?(expr.right)
        when SqlUnary          then contains_window?(expr.expr)
        when SqlCast           then contains_window?(expr.expr)
        when SqlIsNull         then contains_window?(expr.expr)
        when SqlIsBool         then contains_window?(expr.expr)
        when SqlArrayLiteral   then expr.elements.any? { |e| contains_window?(e) }
        when SqlSubscript      then contains_window?(expr.expr) || contains_window?(expr.index)
        when SqlLike           then contains_window?(expr.expr) || contains_window?(expr.pattern)
        when SqlInList         then contains_window?(expr.expr) || expr.list.any? { |e| contains_window?(e) }
        when SqlBetween        then contains_window?(expr.expr) || contains_window?(expr.low) || contains_window?(expr.high)
        when SqlCase
          expr.branches.any? { |c, v| contains_window?(c) || contains_window?(v) } ||
            (expr.else_expr ? contains_window?(expr.else_expr.not_nil!) : false)
        else
          false
        end
      end

      # Plans a non-aggregate `SELECT` containing window functions by extracting
      # window expressions into a `Plan::Window` node followed by final projection.
      private def plan_window_select(
        input : LogicalPlan,
        scope : RelationScope,
        sel : Select,
      ) : LogicalPlan
        in_schema = input.schema
        win_exprs = [] of LogicalExpr
        win_by_key = {} of String => String

        sel.projection.each do |item|
          extract_windows(item.expr, in_schema, scope, win_exprs, win_by_key) if item.is_a?(ExprItem)
        end

        win_plan = Plan::Window.new(input, win_exprs)

        proj_exprs = [] of LogicalExpr
        sel.projection.each do |item|
          case item
          when WildcardItem
            if qual = item.qualifier
              scope.columns_for_alias(qual).each { |c| proj_exprs << ColumnExpr.new(c) }
            else
              in_schema.fields.each { |f| proj_exprs << ColumnExpr.new(f.name) }
            end
          when ExprItem
            e = plan_post_window_expr(item.expr, in_schema, scope, win_by_key)
            proj_exprs << (item.alias_name ? e.alias(item.alias_name.not_nil!) : e)
          end
        end

        Plan::Projection.new(win_plan, proj_exprs)
      end

      # Walks `expr` to collect distinct window function calls into `win_exprs`,
      # recording their synthetic output column names in `win_by_key`.
      private def extract_windows(
        expr : SqlExpr,
        schema : Arrow::Schema,
        scope : RelationScope,
        win_exprs : Array(LogicalExpr),
        win_by_key : Hash(String, String),
      ) : Nil
        case expr
        when SqlFunction
          if over = expr.over
            w = build_window_expr(expr, over, schema, scope)
            key = w.to_s
            unless win_by_key.has_key?(key)
              col_name = "__win_#{win_exprs.size}"
              win_by_key[key] = col_name
              win_exprs << w.alias(col_name)
            end
          else
            expr.args.each { |a| extract_windows(a, schema, scope, win_exprs, win_by_key) }
          end
        when SqlBinary
          extract_windows(expr.left, schema, scope, win_exprs, win_by_key)
          extract_windows(expr.right, schema, scope, win_exprs, win_by_key)
        when SqlExtendedBinary
          extract_windows(expr.left, schema, scope, win_exprs, win_by_key)
          extract_windows(expr.right, schema, scope, win_exprs, win_by_key)
        when SqlUnary  then extract_windows(expr.expr, schema, scope, win_exprs, win_by_key)
        when SqlCast   then extract_windows(expr.expr, schema, scope, win_exprs, win_by_key)
        when SqlIsNull then extract_windows(expr.expr, schema, scope, win_exprs, win_by_key)
        when SqlIsBool then extract_windows(expr.expr, schema, scope, win_exprs, win_by_key)
        when SqlBetween
          extract_windows(expr.expr, schema, scope, win_exprs, win_by_key)
          extract_windows(expr.low, schema, scope, win_exprs, win_by_key)
          extract_windows(expr.high, schema, scope, win_exprs, win_by_key)
        when SqlCase
          expr.branches.each do |c, v|
            extract_windows(c, schema, scope, win_exprs, win_by_key)
            extract_windows(v, schema, scope, win_exprs, win_by_key)
          end
          if e = expr.else_expr
            extract_windows(e, schema, scope, win_exprs, win_by_key)
          end
        end
      end

      # Plans an expression against the output of `Plan::Window`, replacing
      # window function calls with `ColumnExpr` references to their computed columns.
      private def plan_post_window_expr(
        expr : SqlExpr,
        schema : Arrow::Schema,
        scope : RelationScope,
        win_by_key : Hash(String, String),
      ) : LogicalExpr
        case expr
        when SqlFunction
          if over = expr.over
            w = build_window_expr(expr, over, schema, scope)
            return ColumnExpr.new(win_by_key[w.to_s])
          end
          args = Array(LogicalExpr).new(expr.args.size)
          expr.args.each { |a| args << plan_post_window_expr(a, schema, scope, win_by_key).as(LogicalExpr) }
          plan_scalar_function(expr.name, args)
        when SqlBinary
          BinaryExpr.new(
            plan_post_window_expr(expr.left, schema, scope, win_by_key),
            map_binary_op(expr.op),
            plan_post_window_expr(expr.right, schema, scope, win_by_key)
          )
        when SqlExtendedBinary
          ExtendedBinaryExpr.new(
            plan_post_window_expr(expr.left, schema, scope, win_by_key),
            map_extended_op(expr.op),
            plan_post_window_expr(expr.right, schema, scope, win_by_key)
          )
        when SqlUnary
          inner = plan_post_window_expr(expr.expr, schema, scope, win_by_key)
          expr.op.not? ? NotExpr.new(inner) : BinaryExpr.new(LiteralExpr.new(ScalarValue.from(0_i64)), BinaryOp::Sub, inner)
        when SqlCast
          CastExpr.new(plan_post_window_expr(expr.expr, schema, scope, win_by_key), map_data_type(expr.data_type))
        when SqlIsNull
          IsNullExpr.new(plan_post_window_expr(expr.expr, schema, scope, win_by_key), expr.negated?)
        when SqlIsBool
          IsBoolExpr.new(plan_post_window_expr(expr.expr, schema, scope, win_by_key), expected: expr.expected?, negated: expr.negated?)
        else
          plan_expr(expr, schema, scope)
        end
      end

      # Builds a `WindowExpr` from a `SqlFunction` and its `OVER (...)` clause
      # resolved against `schema` and `scope`.
      private def build_window_expr(
        fn : SqlFunction,
        over : SqlWindowSpec,
        schema : Arrow::Schema,
        scope : RelationScope,
      ) : WindowExpr
        wfunc, udwf = resolve_window_func(fn)

        args = Array(LogicalExpr).new(fn.args.size)
        fn.args.each { |a| args << plan_expr(a, schema, scope).as(LogicalExpr) }

        parts = Array(LogicalExpr).new(over.partition_by.size)
        over.partition_by.each { |p| parts << plan_expr(p, schema, scope).as(LogicalExpr) }

        orders = over.order_by.map do |ob|
          SortExpr.new(plan_expr(ob.expr, schema, scope), asc: ob.asc?, nulls_first: ob.nulls_first?)
        end

        WindowExpr.new(wfunc, args, parts, orders, frame: over.frame, udwf: udwf)
      end

      # Plans a scalar SQL function call, lowering `COALESCE` and `NULLIF` to
      # `CaseExpr` and resolving other names via the session's scalar UDF registry.
      private def plan_scalar_function(name : String, args : Array(LogicalExpr)) : LogicalExpr
        up = name.upcase
        if up == "COALESCE"
          raise ParseError.new("COALESCE expects at least 1 argument", Span.new(1, 1, 0)) if args.empty?
          return args[0] if args.size == 1
          branches = Array({LogicalExpr, LogicalExpr}).new(args.size - 1)
          (0...(args.size - 1)).each do |i|
            branches << {IsNullExpr.new(args[i], true).as(LogicalExpr), args[i]}
          end
          return CaseExpr.new(branches, args.last)
        elsif up == "NULLIF"
          raise ParseError.new("NULLIF expects 2 arguments, got #{args.size}", Span.new(1, 1, 0)) unless args.size == 2
          cond = BinaryExpr.new(args[0], BinaryOp::Eq, args[1]).as(LogicalExpr)
          null_lit = LiteralExpr.new(ScalarValue.null(Arrow::DataType.null)).as(LogicalExpr)
          return CaseExpr.new([{cond, null_lit}], args[0])
        end
        udf = @session.udf?(name) || raise UnsupportedError.new("Unknown SQL function #{name.inspect}")
        ScalarUdfExpr.new(udf, args)
      end

      # Returns `true` if `name` matches a built-in SQL aggregate function or a
      # session-registered UDAF.
      private def aggregate_name?(name : String) : Bool
        case name.upcase
        when "COUNT", "SUM", "AVG", "MIN", "MAX", "FIRST", "LAST", "ANY_VALUE",
             "BOOL_AND", "EVERY", "BOOL_OR", "BIT_AND", "BIT_OR", "BIT_XOR",
             "CORR", "COVAR_POP", "COVAR_SAMP",
             "MEDIAN", "PERCENTILE", "PERCENTILE_CONT", "PERCENTILE_DISC",
             "APPROX_PERCENTILE", "APPROX_PERCENTILE_CONT",
             "APPROX_COUNT_DISTINCT",
             "STDDEV", "STDDEV_POP", "STDDEV_SAMP",
             "VARIANCE", "VAR_POP", "VAR_SAMP", "VARIANCE_POP", "VARIANCE_SAMP",
             "STRING_AGG", "ARRAY_AGG"
          true
        else
          !@session.udaf?(name).nil?
        end
      end

      # Extracts and validates the numeric quantile literal (second argument) of
      # a percentile aggregate function (`PERCENTILE_CONT`, `PERCENTILE_DISC`, etc.).
      private def extract_quantile_literal(fn : SqlFunction) : Float64
        raise ParseError.new("#{fn.name.upcase} expects 2 arguments (expr, quantile)", Span.new(1, 1, 0)) unless fn.args.size == 2
        q_arg = fn.args[1]
        case q_arg
        when SqlLiteral
          v = q_arg.value
          case v
          when Float64 then v
          when Float32 then v.to_f64
          when Int64   then v.to_f64
          when Int32   then v.to_f64
          else              raise ParseError.new("#{fn.name.upcase} quantile must be a numeric literal", Span.new(1, 1, 0))
          end
        else
          raise ParseError.new("#{fn.name.upcase} quantile must be a numeric literal", Span.new(1, 1, 0))
        end
      end

      # Attempts to build an `AggregateExpr` for `fn` (including `DISTINCT`,
      # `FILTER (WHERE ...)`, `ORDER BY`, and custom UDAFs), returning `nil` if
      # `fn` is not an aggregate function.
      private def try_build_aggregate(
        fn : SqlFunction,
        schema : Arrow::Schema,
        scope : RelationScope,
      ) : AggregateExpr?
        flt = fn.filter.try { |f| plan_expr(f, schema, scope) }
        ob = Array({LogicalExpr, Bool, Bool}).new(fn.order_by.size)
        fn.order_by.each { |o| ob << {plan_expr(o.expr, schema, scope).as(LogicalExpr), o.asc?, o.nulls_first?} }

        case fn.name.upcase
        when "COUNT"
          if fn.wildcard?
            AggregateExpr.new(AggregateFunc::CountAll, nil, filter: flt, order_by: ob)
          elsif fn.distinct?
            raise ParseError.new("COUNT(DISTINCT ...) expects 1 argument", Span.new(1, 1, 0)) unless fn.args.size == 1
            AggregateExpr.new(AggregateFunc::CountDistinct, plan_expr(fn.args[0], schema, scope), filter: flt, order_by: ob)
          else
            raise ParseError.new("COUNT expects 1 argument", Span.new(1, 1, 0)) unless fn.args.size == 1
            AggregateExpr.new(AggregateFunc::Count, plan_expr(fn.args[0], schema, scope), filter: flt, order_by: ob)
          end
        when "APPROX_COUNT_DISTINCT"
          raise ParseError.new("APPROX_COUNT_DISTINCT expects 1 argument", Span.new(1, 1, 0)) unless fn.args.size == 1
          AggregateExpr.new(AggregateFunc::ApproxCountDistinct, plan_expr(fn.args[0], schema, scope), filter: flt, order_by: ob)
        when "SUM"
          raise ParseError.new("SUM expects 1 argument", Span.new(1, 1, 0)) unless fn.args.size == 1
          func = fn.distinct? ? AggregateFunc::SumDistinct : AggregateFunc::Sum
          AggregateExpr.new(func, plan_expr(fn.args[0], schema, scope), filter: flt, order_by: ob)
        when "AVG"
          raise ParseError.new("AVG expects 1 argument", Span.new(1, 1, 0)) unless fn.args.size == 1
          func = fn.distinct? ? AggregateFunc::AvgDistinct : AggregateFunc::Avg
          AggregateExpr.new(func, plan_expr(fn.args[0], schema, scope), filter: flt, order_by: ob)
        when "MIN"
          raise ParseError.new("MIN expects 1 argument", Span.new(1, 1, 0)) unless fn.args.size == 1
          AggregateExpr.new(AggregateFunc::Min, plan_expr(fn.args[0], schema, scope), filter: flt, order_by: ob)
        when "MAX"
          raise ParseError.new("MAX expects 1 argument", Span.new(1, 1, 0)) unless fn.args.size == 1
          AggregateExpr.new(AggregateFunc::Max, plan_expr(fn.args[0], schema, scope), filter: flt, order_by: ob)
        when "FIRST"
          raise ParseError.new("FIRST expects 1 argument", Span.new(1, 1, 0)) unless fn.args.size == 1
          AggregateExpr.new(AggregateFunc::First, plan_expr(fn.args[0], schema, scope), filter: flt, order_by: ob)
        when "LAST"
          raise ParseError.new("LAST expects 1 argument", Span.new(1, 1, 0)) unless fn.args.size == 1
          AggregateExpr.new(AggregateFunc::Last, plan_expr(fn.args[0], schema, scope), filter: flt, order_by: ob)
        when "ANY_VALUE"
          raise ParseError.new("ANY_VALUE expects 1 argument", Span.new(1, 1, 0)) unless fn.args.size == 1
          AggregateExpr.new(AggregateFunc::AnyValue, plan_expr(fn.args[0], schema, scope), filter: flt, order_by: ob)
        when "BOOL_AND", "EVERY"
          raise ParseError.new("#{fn.name.upcase} expects 1 argument", Span.new(1, 1, 0)) unless fn.args.size == 1
          AggregateExpr.new(AggregateFunc::BoolAnd, plan_expr(fn.args[0], schema, scope), filter: flt, order_by: ob)
        when "BOOL_OR"
          raise ParseError.new("BOOL_OR expects 1 argument", Span.new(1, 1, 0)) unless fn.args.size == 1
          AggregateExpr.new(AggregateFunc::BoolOr, plan_expr(fn.args[0], schema, scope), filter: flt, order_by: ob)
        when "BIT_AND"
          raise ParseError.new("BIT_AND expects 1 argument", Span.new(1, 1, 0)) unless fn.args.size == 1
          AggregateExpr.new(AggregateFunc::BitAnd, plan_expr(fn.args[0], schema, scope), filter: flt, order_by: ob)
        when "BIT_OR"
          raise ParseError.new("BIT_OR expects 1 argument", Span.new(1, 1, 0)) unless fn.args.size == 1
          AggregateExpr.new(AggregateFunc::BitOr, plan_expr(fn.args[0], schema, scope), filter: flt, order_by: ob)
        when "BIT_XOR"
          raise ParseError.new("BIT_XOR expects 1 argument", Span.new(1, 1, 0)) unless fn.args.size == 1
          AggregateExpr.new(AggregateFunc::BitXor, plan_expr(fn.args[0], schema, scope), filter: flt, order_by: ob)
        when "CORR"
          raise ParseError.new("CORR expects 2 arguments (y, x)", Span.new(1, 1, 0)) unless fn.args.size == 2
          AggregateExpr.new(AggregateFunc::Corr, plan_expr(fn.args[0], schema, scope), second_expr: plan_expr(fn.args[1], schema, scope), filter: flt, order_by: ob)
        when "COVAR_POP"
          raise ParseError.new("COVAR_POP expects 2 arguments (y, x)", Span.new(1, 1, 0)) unless fn.args.size == 2
          AggregateExpr.new(AggregateFunc::CovarPop, plan_expr(fn.args[0], schema, scope), second_expr: plan_expr(fn.args[1], schema, scope), filter: flt, order_by: ob)
        when "COVAR_SAMP"
          raise ParseError.new("COVAR_SAMP expects 2 arguments (y, x)", Span.new(1, 1, 0)) unless fn.args.size == 2
          AggregateExpr.new(AggregateFunc::CovarSamp, plan_expr(fn.args[0], schema, scope), second_expr: plan_expr(fn.args[1], schema, scope), filter: flt, order_by: ob)
        when "MEDIAN"
          raise ParseError.new("MEDIAN expects 1 argument", Span.new(1, 1, 0)) unless fn.args.size == 1
          AggregateExpr.new(AggregateFunc::Percentile, plan_expr(fn.args[0], schema, scope), quantile: 0.5, filter: flt, order_by: ob)
        when "PERCENTILE", "PERCENTILE_CONT"
          q = extract_quantile_literal(fn)
          AggregateExpr.new(AggregateFunc::Percentile, plan_expr(fn.args[0], schema, scope), quantile: q, filter: flt, order_by: ob)
        when "PERCENTILE_DISC"
          q = extract_quantile_literal(fn)
          AggregateExpr.new(AggregateFunc::PercentileDisc, plan_expr(fn.args[0], schema, scope), quantile: q, filter: flt, order_by: ob)
        when "APPROX_PERCENTILE", "APPROX_PERCENTILE_CONT"
          q = extract_quantile_literal(fn)
          AggregateExpr.new(AggregateFunc::ApproxPercentile, plan_expr(fn.args[0], schema, scope), quantile: q, filter: flt, order_by: ob)
        when "STDDEV", "STDDEV_SAMP"
          raise ParseError.new("#{fn.name.upcase} expects 1 argument", Span.new(1, 1, 0)) unless fn.args.size == 1
          AggregateExpr.new(AggregateFunc::StddevSamp, plan_expr(fn.args[0], schema, scope), filter: flt, order_by: ob)
        when "STDDEV_POP"
          raise ParseError.new("STDDEV_POP expects 1 argument", Span.new(1, 1, 0)) unless fn.args.size == 1
          AggregateExpr.new(AggregateFunc::StddevPop, plan_expr(fn.args[0], schema, scope), filter: flt, order_by: ob)
        when "VARIANCE", "VAR_SAMP", "VARIANCE_SAMP"
          raise ParseError.new("#{fn.name.upcase} expects 1 argument", Span.new(1, 1, 0)) unless fn.args.size == 1
          AggregateExpr.new(AggregateFunc::VarianceSamp, plan_expr(fn.args[0], schema, scope), filter: flt, order_by: ob)
        when "VAR_POP", "VARIANCE_POP"
          raise ParseError.new("#{fn.name.upcase} expects 1 argument", Span.new(1, 1, 0)) unless fn.args.size == 1
          AggregateExpr.new(AggregateFunc::VariancePop, plan_expr(fn.args[0], schema, scope), filter: flt, order_by: ob)
        when "STRING_AGG"
          unless fn.args.size == 1 || fn.args.size == 2
            raise ParseError.new("STRING_AGG expects 1 or 2 arguments (expr, delimiter?)", Span.new(1, 1, 0))
          end
          delim = if fn.args.size == 2
                    d_arg = fn.args[1]
                    if d_arg.is_a?(SqlLiteral) && d_arg.value.is_a?(String)
                      d_arg.value.as(String)
                    else
                      raise ParseError.new("STRING_AGG delimiter must be a string literal", Span.new(1, 1, 0))
                    end
                  else
                    ","
                  end
          AggregateExpr.new(AggregateFunc::StringAgg, plan_expr(fn.args[0], schema, scope), delimiter: delim, filter: flt, order_by: ob)
        when "ARRAY_AGG"
          raise ParseError.new("ARRAY_AGG expects 1 argument", Span.new(1, 1, 0)) unless fn.args.size == 1
          AggregateExpr.new(AggregateFunc::ArrayAgg, plan_expr(fn.args[0], schema, scope), filter: flt, order_by: ob)
        else
          if udaf = @session.udaf?(fn.name)
            if fn.args.size > 2
              raise ParseError.new("#{fn.name.upcase} expects at most 2 arguments", Span.new(1, 1, 0))
            end
            arg_e = fn.args.size >= 1 ? plan_expr(fn.args[0], schema, scope) : nil
            second_e = fn.args.size >= 2 ? plan_expr(fn.args[1], schema, scope) : nil
            AggregateExpr.new(AggregateFunc::Udf, arg_e, second_expr: second_e, filter: flt, order_by: ob, udaf: udaf)
          else
            nil
          end
        end
      end
    end
  end
end
