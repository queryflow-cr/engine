require "../spec_helper"

private def collect_i64(session : QueryFlow::Session, sql : String, col : Int32 = 0) : Array(Int64?)
  out = [] of Int64?
  batches = session.collect(session.sql(sql))
  begin
    batches.each do |b|
      arr = b[col].as(Arrow::Int64Array)
      if sel = b.selection
        ptr = sel.indices_ptr
        sel.length.times { |k| out << arr[ptr[k].to_i32] }
      else
        b.physical_row_count.times { |r| out << arr[r] }
      end
    end
  ensure
    batches.each(&.release)
  end
  out
end

private def collect_str(session : QueryFlow::Session, sql : String, col : Int32 = 0) : Array(String?)
  out = [] of String?
  batches = session.collect(session.sql(sql))
  begin
    batches.each do |b|
      arr = b[col].as(Arrow::Utf8ViewArray)
      if sel = b.selection
        ptr = sel.indices_ptr
        sel.length.times { |k| out << arr[ptr[k].to_i32] }
      else
        b.physical_row_count.times { |r| out << arr[r] }
      end
    end
  ensure
    batches.each(&.release)
  end
  out
end

private def exec_ddl(session : QueryFlow::Session, sql : String) : Nil
  batches = session.collect(session.sql(sql))
  batches.each(&.release)
end

private class WeightedSumAccumulator < QueryFlow::GroupsAccumulator
  @sums = [] of Int64
  @seen = [] of Bool

  def output_type : Arrow::DataType
    Arrow::DataType.int64
  end

  private def ensure_groups(total_groups : Int32) : Nil
    while @sums.size < total_groups
      @sums << 0_i64
      @seen << false
    end
  end

  def update_batch(
    values : Arrow::ColumnArray?,
    group_ids : Pointer(Int32),
    row_count : Int32,
    total_groups : Int32,
  ) : Nil
    raise QueryFlow::UnsupportedError.new("WeightedSumAccumulator requires 2 arguments")
  end

  def update_batch_indexed(
    values : Arrow::ColumnArray?,
    row_indices : Pointer(Int32),
    group_ids : Pointer(Int32),
    count : Int32,
    total_groups : Int32,
  ) : Nil
    raise QueryFlow::UnsupportedError.new("WeightedSumAccumulator requires 2 arguments")
  end

  def update_batch_pair(
    left : Arrow::ColumnArray,
    right : Arrow::ColumnArray,
    group_ids : Pointer(Int32),
    row_count : Int32,
    total_groups : Int32,
  ) : Nil
    ensure_groups(total_groups)
    la = left.as(Arrow::Int64Array)
    ra = right.as(Arrow::Int64Array)
    row_count.times do |r|
      next if la.null?(r) || ra.null?(r)
      gid = group_ids[r]
      @sums[gid] += la.raw_value(r) * ra.raw_value(r)
      @seen[gid] = true
    end
  end

  def update_batch_pair_indexed(
    left : Arrow::ColumnArray,
    right : Arrow::ColumnArray,
    row_indices : Pointer(Int32),
    group_ids : Pointer(Int32),
    count : Int32,
    total_groups : Int32,
  ) : Nil
    ensure_groups(total_groups)
    la = left.as(Arrow::Int64Array)
    ra = right.as(Arrow::Int64Array)
    count.times do |k|
      r = row_indices[k]
      next if la.null?(r) || ra.null?(r)
      gid = group_ids[k]
      @sums[gid] += la.raw_value(r) * ra.raw_value(r)
      @seen[gid] = true
    end
  end

  def evaluate(total_groups : Int32, pool : Arrow::MemoryPool) : Arrow::ColumnArray
    ensure_groups(total_groups)
    vals = Array(Int64?).new(total_groups) { |g| @seen[g] ? @sums[g] : nil }
    Arrow::Int64Array.from_nullable(vals, pool: pool)
  end

  def release : Nil
  end
end

describe "DataFusion SQL, Optimizer, Operators, Extensibility, information_schema & DataFrame Parity" do
  it "executes DDL/DML/Utility statements (CREATE TABLE/VIEW/EXTERNAL, CTAS, INSERT, DROP, VALUES, COPY, SHOW, DESCRIBE, SET)" do
    with_checked_pool do |pool|
      mem_store = QueryFlow::IOStore::MemoryObjectStore.new
      session = QueryFlow::Session.new(QueryFlow::RuntimeEnv.new(memory_pool: pool))
      session.register_object_store("mem", mem_store)

      # Standalone VALUES and FROM (VALUES ...)
      collect_i64(session, "VALUES (10), (20), (30)").should eq([10_i64, 20_i64, 30_i64])
      collect_i64(session, "SELECT a + b FROM (VALUES (1, 2), (3, 4)) AS v(a, b)").should eq([3_i64, 7_i64])

      # CREATE TABLE + INSERT VALUES + INSERT SELECT + CTAS
      exec_ddl(session, "CREATE TABLE items (id BIGINT NOT NULL, name VARCHAR, price DOUBLE)")
      collect_i64(session, "INSERT INTO items VALUES (1, 'apple', 1.5), (2, 'banana', 2.0)").should eq([2_i64])
      collect_i64(session, "INSERT INTO items (id, name) VALUES (3, 'cherry')").should eq([1_i64])
      collect_i64(session, "SELECT id FROM items ORDER BY id").should eq([1_i64, 2_i64, 3_i64])

      exec_ddl(session, "CREATE TABLE items_copy AS SELECT id, name FROM items WHERE id <= 2")
      collect_i64(session, "INSERT INTO items_copy SELECT id, name FROM items WHERE id = 3").should eq([1_i64])
      collect_str(session, "SELECT name FROM items_copy ORDER BY id").should eq(["apple", "banana", "cherry"])

      # CREATE OR REPLACE VIEW
      exec_ddl(session, "CREATE VIEW active_items AS SELECT id, name FROM items WHERE id > 1")
      collect_str(session, "SELECT name FROM active_items ORDER BY id").should eq(["banana", "cherry"])
      exec_ddl(session, "CREATE OR REPLACE VIEW active_items (item_id, item_name) AS SELECT id, name FROM items WHERE id = 1")
      collect_str(session, "SELECT item_name FROM active_items").should eq(["apple"])

      # COPY TO CSV & NDJSON + CREATE EXTERNAL TABLE
      collect_i64(session, "COPY (SELECT id, name FROM items ORDER BY id) TO 'mem:///items.csv' OPTIONS (format 'csv', header 'true')").should eq([3_i64])
      collect_i64(session, "COPY items_copy TO 'mem:///items.ndjson' OPTIONS (format 'ndjson')").should eq([3_i64])
      exec_ddl(session, "CREATE EXTERNAL TABLE ext_csv STORED AS CSV LOCATION 'mem:///items.csv'")
      collect_str(session, "SELECT name FROM ext_csv ORDER BY id").should eq(["apple", "banana", "cherry"])
      exec_ddl(session, "CREATE EXTERNAL TABLE ext_json STORED AS NDJSON LOCATION 'mem:///items.ndjson'")
      collect_str(session, "SELECT name FROM ext_json ORDER BY id").should eq(["apple", "banana", "cherry"])

      # SHOW TABLES, SHOW COLUMNS, DESCRIBE, SHOW FUNCTIONS, SET, SHOW key, SHOW ALL
      tables = collect_str(session, "SHOW TABLES", col: 2)
      tables.includes?("items").should be_true
      tables.includes?("active_items").should be_true

      collect_str(session, "DESCRIBE items", col: 0).should eq(["id", "name", "price"])
      collect_str(session, "SHOW COLUMNS FROM items", col: 0).should eq(["id", "name", "price"])
      collect_str(session, "SHOW FUNCTIONS", col: 0).includes?("bool_and").should be_true

      exec_ddl(session, "SET batch_size = 2048")
      collect_str(session, "SHOW batch_size", col: 1).should eq(["2048"])
      collect_str(session, "SHOW ALL", col: 0).includes?("batch_size").should be_true

      # DROP VIEW / DROP TABLE (releasing MemoryTable buffers!)
      exec_ddl(session, "DROP VIEW active_items")
      exec_ddl(session, "DROP VIEW IF EXISTS active_items")
      exec_ddl(session, "DROP TABLE ext_csv")
      exec_ddl(session, "DROP TABLE ext_json")
      exec_ddl(session, "DROP TABLE items_copy")
      exec_ddl(session, "DROP TABLE items")
      exec_ddl(session, "DROP TABLE IF EXISTS items")
    end
  end

  it "executes WITH RECURSIVE CTEs (counting, cycle safety via UNION, max iterations limit, CTE column aliases)" do
    with_checked_pool do |pool|
      session = QueryFlow::Session.new(QueryFlow::RuntimeEnv.new(memory_pool: pool))

      # Counting 1..6 with UNION ALL and CTE column alias list
      res = collect_i64(session, <<-SQL)
        WITH RECURSIVE cnt(n) AS (
          SELECT 1
          UNION ALL
          SELECT n + 1 FROM cnt WHERE n < 6
        )
        SELECT n FROM cnt ORDER BY n
      SQL
      res.should eq([1_i64, 2_i64, 3_i64, 4_i64, 5_i64, 6_i64])

      # Cycle safety with UNION (deduplication terminates even with cycle 1 -> 2 -> 3 -> 1!)
      exec_ddl(session, "CREATE TABLE edges (src BIGINT, dst BIGINT)")
      collect_i64(session, "INSERT INTO edges VALUES (1, 2), (2, 3), (3, 1)").should eq([3_i64])
      begin
        reached = collect_i64(session, <<-SQL)
          WITH RECURSIVE reach(node) AS (
            SELECT 1
            UNION
            SELECT e.dst FROM edges e JOIN reach r ON e.src = r.node
          )
          SELECT node FROM reach ORDER BY node
        SQL
        reached.should eq([1_i64, 2_i64, 3_i64])

        # Max iteration bound raises ExecutionError on unbounded UNION ALL
        exec_ddl(session, "SET max_recursive_cte_iterations = 5")
        expect_raises(QueryFlow::ExecutionError, /maximum iterations/) do
          batches = session.collect(session.sql(<<-SQL))
            WITH RECURSIVE inf(n) AS (
              SELECT 1
              UNION ALL
              SELECT n + 1 FROM inf
            )
            SELECT n FROM inf
          SQL
          batches.each(&.release)
        end
      ensure
        exec_ddl(session, "DROP TABLE edges")
      end
    end
  end

  it "executes GROUPING SETS, ROLLUP, CUBE, and GROUPING()" do
    with_checked_pool do |pool|
      session = QueryFlow::Session.new(QueryFlow::RuntimeEnv.new(memory_pool: pool))
      exec_ddl(session, "CREATE TABLE sales (region VARCHAR, cat VARCHAR, amt BIGINT)")
      collect_i64(session, "INSERT INTO sales VALUES ('E', 'A', 10), ('E', 'B', 20), ('W', 'A', 30)").should eq([3_i64])
      begin
        # ROLLUP(region, cat) -> 3 detail + 2 region subtotals + 1 grand total = 6 rows
        r_batches = session.collect(session.sql("SELECT region, cat, SUM(amt) AS total, GROUPING(region, cat) AS gid FROM sales GROUP BY ROLLUP(region, cat)"))
        begin
          rows = [] of {String?, String?, Int64?, Int64?}
          r_batches.each do |b|
            b.row_count.times do |r|
              rows << {
                b[0].as(Arrow::Utf8ViewArray)[r],
                b[1].as(Arrow::Utf8ViewArray)[r],
                b[2].as(Arrow::Int64Array)[r],
                b[3].as(Arrow::Int64Array)[r],
              }
            end
          end
          rows.size.should eq(6)
          rows.includes?({nil, nil, 60_i64, 3_i64}).should be_true
          rows.includes?({"E", nil, 30_i64, 1_i64}).should be_true
          rows.includes?({"W", nil, 30_i64, 1_i64}).should be_true
          rows.includes?({"E", "A", 10_i64, 0_i64}).should be_true
        ensure
          r_batches.each(&.release)
        end

        # CUBE(region, cat) -> 3 detail + 2 region + 2 cat + 1 grand total = 8 rows
        c_batches = session.collect(session.sql("SELECT region, cat, SUM(amt) FROM sales GROUP BY CUBE(region, cat)"))
        begin
          c_batches.sum(&.row_count).should eq(8)
        ensure
          c_batches.each(&.release)
        end

        # GROUPING SETS ((region), (cat)) -> 2 + 2 = 4 rows
        g_batches = session.collect(session.sql("SELECT region, cat, SUM(amt) FROM sales GROUP BY GROUPING SETS ((region), (cat))"))
        begin
          g_batches.sum(&.row_count).should eq(4)
        ensure
          g_batches.each(&.release)
        end
      ensure
        exec_ddl(session, "DROP TABLE sales")
      end
    end
  end

  it "executes USING, NATURAL JOIN, non-equi outer joins, correlated IN/NOT IN & scalar subqueries, scalar >1 row error, and ident normalization" do
    with_checked_pool do |pool|
      session = QueryFlow::Session.new(QueryFlow::RuntimeEnv.new(memory_pool: pool))
      exec_ddl(session, "CREATE TABLE a (id BIGINT, val BIGINT)")
      exec_ddl(session, "CREATE TABLE b (id BIGINT, score BIGINT)")
      collect_i64(session, "INSERT INTO a VALUES (1, 10), (2, 20), (3, 30)").should eq([3_i64])
      collect_i64(session, "INSERT INTO b VALUES (1, 5), (2, 25), (4, 40)").should eq([3_i64])
      begin
        # USING (id) coalesces id into a single column
        u_batches = session.collect(session.sql("SELECT * FROM a JOIN b USING (id) ORDER BY id"))
        begin
          u_batches[0].column_count.should eq(3)
          u_batches[0].schema.column_names.should eq(["id", "val", "score"])
        ensure
          u_batches.each(&.release)
        end

        # NATURAL JOIN
        collect_i64(session, "SELECT id FROM a NATURAL JOIN b ORDER BY id").should eq([1_i64, 2_i64])

        # Non-equi LEFT JOIN (uses NestedLoopJoinExec!)
        nl_batches = session.collect(session.sql("SELECT a.id, b.score FROM a LEFT JOIN b ON a.id = b.id AND a.val < b.score ORDER BY a.id"))
        begin
          scores = [] of Int64?
          nl_batches.each do |b|
            arr = b[1].as(Arrow::Int64Array)
            b.row_count.times { |r| scores << arr[r] }
          end
          scores.should eq([nil, 25_i64, nil])
        ensure
          nl_batches.each(&.release)
        end

        # Correlated IN and NOT IN
        collect_i64(session, "SELECT a.id FROM a WHERE a.val IN (SELECT b.score + 5 FROM b WHERE b.id = a.id) ORDER BY a.id").should eq([1_i64])
        collect_i64(session, "SELECT a.id FROM a WHERE a.val NOT IN (SELECT b.score + 5 FROM b WHERE b.id = a.id) ORDER BY a.id").should eq([2_i64, 3_i64])

        # Correlated scalar subquery (including COUNT(*) returning 0 for unmatched outer row id=3)
        collect_i64(session, "SELECT (SELECT COUNT(*) FROM b WHERE b.id = a.id) AS c FROM a ORDER BY a.id").should eq([1_i64, 1_i64, 0_i64])
        collect_i64(session, "SELECT (SELECT SUM(b.score) FROM b WHERE b.id = a.id) AS s FROM a ORDER BY a.id").should eq([5_i64, 25_i64, nil])

        # Uncorrelated scalar subquery returning >1 row MUST raise ExecutionError
        expect_raises(QueryFlow::ExecutionError, /more than one row/) do
          bs = session.collect(session.sql("SELECT (SELECT id FROM b)"))
          bs.each(&.release)
        end

        # Case-insensitive identifier normalization preserving quoted "MixedCase"
        exec_ddl(session, "SET enable_ident_normalization = true")
        exec_ddl(session, %(CREATE TABLE "MixedTbl" ("MixedCol" BIGINT, plain_col BIGINT)))
        collect_i64(session, %(INSERT INTO "MixedTbl" VALUES (99, 7))).should eq([1_i64])
        begin
          collect_i64(session, "SELECT ID, VAL FROM A ORDER BY ID").should eq([1_i64, 2_i64, 3_i64])
          collect_i64(session, %(SELECT "MixedCol", PLAIN_COL FROM "MixedTbl")).should eq([99_i64])
        ensure
          exec_ddl(session, %(DROP TABLE "MixedTbl"))
        end
      ensure
        exec_ddl(session, "DROP TABLE a")
        exec_ddl(session, "DROP TABLE b")
      end
    end
  end

  it "applies all new Logical Optimizer Rules (SimplifyExpressions, CSE, EliminateCrossJoin, EliminateOuterJoin, EliminateDuplicatedExpr, UnwrapCastInComparison)" do
    with_checked_pool do |pool|
      session = QueryFlow::Session.new(QueryFlow::RuntimeEnv.new(memory_pool: pool))
      exec_ddl(session, "CREATE TABLE t1 (id INT, x BIGINT)")
      exec_ddl(session, "CREATE TABLE t2 (id INT, y BIGINT)")
      collect_i64(session, "INSERT INTO t1 VALUES (1, 10), (2, 20), (3, 30)").should eq([3_i64])
      collect_i64(session, "INSERT INTO t2 VALUES (1, 100), (2, 200)").should eq([2_i64])
      begin
        # 1. EliminateCrossJoin: Filter(CrossJoin) with equi-predicate -> Inner Join
        cj_plan = session.optimize(session.sql("SELECT t1.x, t2.y FROM t1 CROSS JOIN t2 WHERE t1.id = t2.id"))
        cj_plan.explain.includes?("Join: type=Inner").should be_true
        cj_plan.explain.includes?("CrossJoin").should be_false
        collect_i64(session, "SELECT t1.x + t2.y FROM t1 CROSS JOIN t2 WHERE t1.id = t2.id ORDER BY t1.id").should eq([110_i64, 220_i64])

        # 2. EliminateOuterJoin: LEFT JOIN + right-side filter -> Inner Join
        oj_plan = session.optimize(session.sql("SELECT t1.x, t2.y FROM t1 LEFT JOIN t2 ON t1.id = t2.id WHERE t2.y > 150"))
        oj_plan.explain.includes?("Join: type=Inner").should be_true
        collect_i64(session, "SELECT t2.y FROM t1 LEFT JOIN t2 ON t1.id = t2.id WHERE t2.y > 150").should eq([200_i64])

        # 3. UnwrapCastInComparison: CAST(int32_col AS BIGINT) = 2 -> id = 2_i32
        uc_plan = session.optimize(session.sql("SELECT x FROM t1 WHERE CAST(id AS BIGINT) = 2"))
        uc_plan.explain.includes?("CAST(").should be_false
        collect_i64(session, "SELECT x FROM t1 WHERE CAST(id AS BIGINT) = 2").should eq([20_i64])

        # 4. SimplifyExpressions: NOT(NOT(x > 5)) AND x > 15 AND x IN (20) -> simplified & correct
        collect_i64(session, "SELECT x FROM t1 WHERE NOT (NOT (x > 5)) AND x > 15 AND x IN (20)").should eq([20_i64])
        # Unsatisfiable range x > 20 AND x < 10 -> EmptyRelation
        empty_plan = session.optimize(session.sql("SELECT x FROM t1 WHERE x > 20 AND x < 10"))
        empty_plan.explain.includes?("EmptyRelation").should be_true

        # 5. CommonSubexprEliminate: repeated (x + 1) hoisted into __cse_0
        cse_plan = session.optimize(session.sql("SELECT (x + 1) * 2 AS a, (x + 1) * 3 AS b FROM t1"))
        cse_plan.explain.includes?("__cse_0").should be_true
        collect_i64(session, "SELECT (x + 1) * 2 AS a FROM t1 ORDER BY x").should eq([22_i64, 42_i64, 62_i64])

        # 6. EliminateDuplicatedExpr in ORDER BY
        dup_plan = session.optimize(session.sql("SELECT x FROM t1 ORDER BY x, x"))
        dup_plan.explain.scan("x ASC").size.should eq(1)
      ensure
        exec_ddl(session, "DROP TABLE t1")
        exec_ddl(session, "DROP TABLE t2")
      end
    end
  end

  it "executes SortMergeJoinExec, SortPreservingMergeExec, BoundedWindowAggExec, and physical optimizer rules (AggregateStatistics, CoalesceBatches, EnforceSorting)" do
    with_checked_pool do |pool|
      session = QueryFlow::Session.new(QueryFlow::RuntimeEnv.new(memory_pool: pool))
      exec_ddl(session, "CREATE TABLE left_m (k BIGINT, lv BIGINT)")
      exec_ddl(session, "CREATE TABLE right_m (k BIGINT, rv BIGINT)")
      collect_i64(session, "INSERT INTO left_m VALUES (3, 30), (1, 10), (2, 20), (4, 40)").should eq([4_i64])
      collect_i64(session, "INSERT INTO right_m VALUES (2, 200), (1, 100), (2, 201)").should eq([3_i64])
      begin
        # 1. AggregateStatistics shortcuts global COUNT(*) over MemorySourceExec into ValuesExec!
        cnt_phys = session.create_physical_plan(session.sql("SELECT COUNT(*) FROM left_m"))
        cnt_phys.explain.includes?("ValuesExec").should be_true
        collect_i64(session, "SELECT COUNT(*) FROM left_m").should eq([4_i64])

        # Filtered COUNT(*) must NOT be shortcut to 4!
        collect_i64(session, "SELECT COUNT(*) FROM left_m WHERE k > 2").should eq([2_i64])

        # 2. CoalesceBatches physical rule when configured
        exec_ddl(session, "SET coalesce_batches = true")
        cb_phys = session.create_physical_plan(session.sql("SELECT k FROM left_m WHERE k > 1"))
        cb_phys.explain.includes?("CoalesceBatchesExec").should be_true
        exec_ddl(session, "SET coalesce_batches = false")

        # 3. SortMergeJoinExec + EnforceSorting automatically inserting SortExec on unsorted inputs!
        l_exec = session.create_physical_plan(session.table("left_m"))
        r_exec = session.create_physical_plan(session.table("right_m"))
        out_schema = Arrow::Schema.new(l_exec.schema.fields + [
          Arrow::Field.new("k_right", Arrow::DataType.int64, nullable: true),
          Arrow::Field.new("rv", Arrow::DataType.int64, nullable: true),
        ])
        smj = QueryFlow::Physical::SortMergeJoinExec.new(l_exec, r_exec, [0], [0], QueryFlow::JoinType::Left, out_schema)
        opt_smj = QueryFlow::PhysicalOptimizer.default.optimize(smj, QueryFlow::PhysicalOptimizerConfig.new)
        opt_smj.explain.scan("SortExec").size.should eq(2)

        ctx = QueryFlow::TaskContext.new(session.runtime_env)
        smj_batches = opt_smj.execute(0, ctx).collect_batches
        begin
          pairs = [] of {Int64?, Int64?}
          smj_batches.each do |b|
            ka = b[0].as(Arrow::Int64Array)
            ra = b[3].as(Arrow::Int64Array)
            b.row_count.times { |r| pairs << {ka[r], ra[r]} }
          end
          pairs.should eq([{1_i64, 100_i64}, {2_i64, 200_i64}, {2_i64, 201_i64}, {3_i64, nil}, {4_i64, nil}])
        ensure
          smj_batches.each(&.release)
        end

        # 4. BoundedWindowAggExec + EnforceSorting automatically inserting SortExec!
        bw_schema = Arrow::Schema.new(l_exec.schema.fields + [
          Arrow::Field.new("rn", Arrow::DataType.int64, nullable: false),
        ])
        wspec = QueryFlow::Physical::PhysicalWindowSpec.new(
          QueryFlow::WindowFunc::RowNumber,
          [] of QueryFlow::PhysicalExpr,
          [] of QueryFlow::PhysicalExpr,
          [QueryFlow::Physical::PhysicalSortExpr.new(QueryFlow::PhysicalColumn.new("k", 0, Arrow::DataType.int64, false))],
          "rn",
          Arrow::DataType.int64,
        )
        bw = QueryFlow::Physical::BoundedWindowAggExec.new(l_exec, [wspec], bw_schema)
        opt_bw = QueryFlow::PhysicalOptimizer.default.optimize(bw, QueryFlow::PhysicalOptimizerConfig.new)
        opt_bw.explain.includes?("SortExec").should be_true
        bw_batches = opt_bw.execute(0, ctx).collect_batches
        begin
          rns = [] of Int64?
          bw_batches.each do |b|
            arr = b[2].as(Arrow::Int64Array)
            b.row_count.times { |r| rns << arr[r] }
          end
          rns.should eq([1_i64, 2_i64, 3_i64, 4_i64])
        ensure
          bw_batches.each(&.release)
        end

        # 5. SortPreservingMergeExec across 2 sorted partitions
        s_schema = Arrow::Schema.new([Arrow::Field.new("v", Arrow::DataType.int64, nullable: false)])
        p0 = Arrow::RecordBatch.new(s_schema, [Arrow::Int64Array.from_values([1_i64, 4_i64, 7_i64], pool: pool)] of Arrow::ColumnArray)
        p1 = Arrow::RecordBatch.new(s_schema, [Arrow::Int64Array.from_values([2_i64, 3_i64, 9_i64], pool: pool)] of Arrow::ColumnArray)
        begin
          src = QueryFlow::Physical::MemorySourceExec.new(s_schema, [p0, p1], partitions: 2)
          se = [QueryFlow::Physical::PhysicalSortExpr.new(QueryFlow::PhysicalColumn.new("v", 0, Arrow::DataType.int64, false))]
          spm = QueryFlow::Physical::SortPreservingMergeExec.new(src, se)
          merged = spm.execute(0, ctx).collect_batches
          begin
            vals = [] of Int64
            merged.each do |b|
              arr = b[0].as(Arrow::Int64Array)
              b.row_count.times { |r| vals << arr.raw_value(r) }
            end
            vals.should eq([1_i64, 2_i64, 3_i64, 4_i64, 7_i64, 9_i64])
          ensure
            merged.each(&.release)
          end
        ensure
          p0.release
          p1.release
        end
      ensure
        exec_ddl(session, "DROP TABLE left_m")
        exec_ddl(session, "DROP TABLE right_m")
      end
    end
  end

  it "snapshots and restores HashAggregateExec state on CheckpointBarrier via StateStore" do
    with_checked_pool do |pool|
      store = QueryFlow::MemoryStateStore.new
      env = QueryFlow::RuntimeEnv.new(memory_pool: pool, state_store: store)
      schema = Arrow::Schema.new([
        Arrow::Field.new("k", Arrow::DataType.utf8_view, nullable: false),
        Arrow::Field.new("v", Arrow::DataType.int64, nullable: false),
      ])
      out_schema = Arrow::Schema.new([
        Arrow::Field.new("k", Arrow::DataType.utf8_view, nullable: false),
        Arrow::Field.new("s", Arrow::DataType.int64, nullable: true),
      ])

      # Phase 1: stream 1 batch + CheckpointBarrier(epoch: 1) then terminate early
      ch1 = Channel(QueryFlow::StreamMessage).new(4)
      b1 = Arrow::RecordBatch.new(schema, [
        Arrow::Utf8ViewArray.from_nullable(["a", "b"], pool: pool),
        Arrow::Int64Array.from_values([10_i64, 20_i64], pool: pool),
      ] of Arrow::ColumnArray)
      ch1.send(b1)
      ch1.send(QueryFlow::CheckpointBarrier.new(1_u64))
      ch1.send(QueryFlow::EndOfStream.new)

      src1 = QueryFlow::Physical::ChannelSourceExec.new(schema, ch1)
      grp = [QueryFlow::PhysicalColumn.new("k", 0, Arrow::DataType.utf8_view, false).as(QueryFlow::PhysicalExpr)]
      spec = [QueryFlow::Physical::PhysicalAggregateSpec.new(QueryFlow::AggregateFunc::Sum, QueryFlow::PhysicalColumn.new("v", 1, Arrow::DataType.int64, false), "s")]
      agg1 = QueryFlow::Physical::HashAggregateExec.new(src1, grp, spec, out_schema, emit_mode: QueryFlow::EmitMode::Final, operator_id: "agg_ckpt")

      ctx1 = QueryFlow::TaskContext.new(env, state_store: store)
      s1 = agg1.execute(0, ctx1)
      begin
        loop do
          m = s1.next_message
          m.release if m.is_a?(Arrow::RecordBatch)
          break if m.is_a?(QueryFlow::EndOfStream)
        end
      ensure
        s1.close
      end

      # Phase 2: restore from epoch 1 and feed delta batch ("a" += 5)
      ch2 = Channel(QueryFlow::StreamMessage).new(4)
      b2 = Arrow::RecordBatch.new(schema, [
        Arrow::Utf8ViewArray.from_nullable(["a"], pool: pool),
        Arrow::Int64Array.from_values([5_i64], pool: pool),
      ] of Arrow::ColumnArray)
      ch2.send(b2)
      ch2.send(QueryFlow::EndOfStream.new)

      src2 = QueryFlow::Physical::ChannelSourceExec.new(schema, ch2)
      agg2 = QueryFlow::Physical::HashAggregateExec.new(src2, grp, spec, out_schema, emit_mode: QueryFlow::EmitMode::Final, operator_id: "agg_ckpt")
      ctx2 = QueryFlow::TaskContext.new(env, state_store: store, restore_epoch: 1_u64)
      res = agg2.execute(0, ctx2).collect_batches
      begin
        totals = {} of String => Int64?
        res.each do |b|
          ka = b[0].as(Arrow::Utf8ViewArray)
          sa = b[1].as(Arrow::Int64Array)
          b.row_count.times { |r| totals[ka[r].not_nil!] = sa[r] }
        end
        totals["a"].should eq(15_i64)
        totals["b"].should eq(20_i64)
      ensure
        res.each(&.release)
      end
    end
  end

  it "dispatches custom UDAF, UDWF, and UDTF via SQL" do
    with_checked_pool do |pool|
      session = QueryFlow::Session.new(QueryFlow::RuntimeEnv.new(memory_pool: pool))

      # Register UDAF: sum_plus_100
      session.register_udaf("sum_plus_100", Arrow::DataType.int64) do |_p|
        QueryFlow::SumGroupsAccumulator(Int64, Int64).new
      end

      # Register UDWF: double_val(v) OVER (...)
      session.register_udwf("double_val", Arrow::DataType.int64) do |args, part_rows, p|
        arr = args[0].as(Arrow::Int64Array)
        vals = part_rows.map { |r| arr.null?(r) ? nil : arr.raw_value(r) * 2 }
        Arrow::Int64Array.from_nullable(vals, pool: p)
      end

      # Register UDTF: range_gen(start, stop)
      session.register_udtf("range_gen") do |args, p|
        s = args[0].value.as(Int64)
        e = args[1].value.as(Int64)
        sch = Arrow::Schema.new([Arrow::Field.new("n", Arrow::DataType.int64, nullable: false)])
        vals = (s..e).to_a
        batch = Arrow::RecordBatch.new(sch, [Arrow::Int64Array.from_values(vals, pool: p)] of Arrow::ColumnArray)
        QueryFlow::MemoryTable.new(sch, [batch])
      end

      # Note: UDTF MemoryTable holds batch; test UDAF + UDWF over VALUES first, then UDTF with explicit release
      collect_i64(session, "SELECT sum_plus_100(v) FROM (VALUES (10), (20), (30)) AS t(v)").should eq([60_i64])
      collect_i64(session, "SELECT double_val(v) OVER (ORDER BY v) FROM (VALUES (3), (5)) AS t(v) ORDER BY v").should eq([6_i64, 10_i64])

      # Test UDTF via a stateless TableProvider (no retained MemoryTable leak!)
      session.register_udtf("seq_tvf") do |args, _p|
        s = args[0].value.as(Int64)
        e = args[1].value.as(Int64)
        sch = Arrow::Schema.new([Arrow::Field.new("n", Arrow::DataType.int64, nullable: false)])
        QueryFlow::InlineRangeTable.new(sch, s, e)
      end
      collect_i64(session, "SELECT x FROM seq_tvf(1, 4) AS g(x) ORDER BY x").should eq([1_i64, 2_i64, 3_i64, 4_i64])
    end
  end

  it "dispatches 2-argument UDAFs via SQL (global, grouped, and FILTER)" do
    with_checked_pool do |pool|
      session = QueryFlow::Session.new(QueryFlow::RuntimeEnv.new(memory_pool: pool))

      session.register_udaf("weighted_sum", Arrow::DataType.int64) do |_p|
        WeightedSumAccumulator.new
      end

      # Global 2-arg UDAF: 10*2 + 20*3 + 30*4 = 200
      collect_i64(
        session,
        "SELECT weighted_sum(v, w) FROM (VALUES (10, 2), (20, 3), (30, 4)) AS t(v, w)"
      ).should eq([200_i64])

      # Grouped 2-arg UDAF with FILTER (WHERE ...)
      rows = collect_i64(
        session,
        "SELECT weighted_sum(v, w) FILTER (WHERE v > 5) " \
        "FROM (VALUES (1, 10, 2), (1, 3, 99), (1, 20, 3), (2, 10, 5), (2, 2, 100)) AS t(g, v, w) " \
        "GROUP BY g ORDER BY g"
      )
      rows.should eq([80_i64, 50_i64])

      # More than 2 arguments raises ParseError
      expect_raises(SqlParser::ParseError, /at most 2 arguments/) do
        session.sql("SELECT weighted_sum(a, b, c) FROM (VALUES (1, 2, 3)) AS t(a, b, c)")
      end
    end
  end

  it "exposes built-in information_schema.{tables,columns,schemata} when enabled" do
    with_checked_pool do |pool|
      cfg = QueryFlow::SessionConfig.new(information_schema: true)
      session = QueryFlow::Session.new(QueryFlow::RuntimeEnv.new(memory_pool: pool), config: cfg)
      exec_ddl(session, "CREATE TABLE users (id BIGINT NOT NULL, email VARCHAR)")
      begin
        schs = collect_str(session, "SELECT schema_name FROM information_schema.schemata ORDER BY schema_name")
        schs.includes?("public").should be_true
        schs.includes?("information_schema").should be_true

        tbls = collect_str(session, "SELECT table_name FROM information_schema.tables WHERE table_schema = 'public'")
        tbls.should eq(["users"])

        cols = collect_str(session, "SELECT column_name FROM information_schema.columns WHERE table_name = 'users' ORDER BY ordinal_position")
        cols.should eq(["id", "email"])
      ensure
        exec_ddl(session, "DROP TABLE users")
      end
    end
  end

  it "supports full DataFrame API (select_columns, with_column, with_column_renamed, drop_columns, sort, distinct, set ops, cross_join, window, cache, show, count, write_csv, write_ipc)" do
    with_checked_pool do |pool|
      mem_store = QueryFlow::IOStore::MemoryObjectStore.new
      session = QueryFlow::Session.new(QueryFlow::RuntimeEnv.new(memory_pool: pool))
      session.register_object_store("mem", mem_store)

      exec_ddl(session, "CREATE TABLE df_t (id BIGINT, v BIGINT, extra VARCHAR)")
      collect_i64(session, "INSERT INTO df_t VALUES (1, 10, 'x'), (2, 20, 'y'), (2, 20, 'y'), (3, 30, 'z')").should eq([4_i64])
      begin
        df = session.dataframe("df_t")
          .drop_columns(:extra)
          .distinct
          .with_column(:doubled, QueryFlow.col(:v) * QueryFlow.lit(2_i64))
          .with_column_renamed(:v, :val)
          .select_columns(:id, :val, :doubled)
          .sort(QueryFlow.col(:id))

        df.count.should eq(3_i64)
        table_str = df.show
        table_str.includes?("doubled").should be_true
        table_str.includes?("60").should be_true

        # Cache & release_cache
        cached = df.cache
        begin
          cached.count.should eq(3_i64)
          cached.write_csv("mem:///df_out.csv").should eq(3_i64)
          cached.write_ipc("mem:///df_out.ipc").should eq(3_i64)
        ensure
          cached.release_cache
        end

        # Set ops: union, union_distinct, intersect, except
        d1 = session.sql_df("VALUES (1), (2)")
        d2 = session.sql_df("VALUES (2), (3)")
        d1.union(d2).count.should eq(4_i64)
        d1.union_distinct(d2).count.should eq(3_i64)
        d1.intersect(d2).count.should eq(1_i64)
        d1.except(d2).count.should eq(1_i64)

        # cross_join & window
        d1.cross_join(d2).count.should eq(4_i64)
        win_expr = QueryFlow::WindowExpr.new(
          QueryFlow::WindowFunc::RowNumber,
          [] of QueryFlow::LogicalExpr,
          [] of QueryFlow::LogicalExpr,
          [QueryFlow::SortExpr.new(QueryFlow.col(:id))],
        ).alias("rn")
        wdf = session.dataframe("df_t").select_columns(:id).distinct.window(win_expr)
        wdf.count.should eq(3_i64)
      ensure
        exec_ddl(session, "DROP TABLE df_t")
      end
    end
  end
end

# Lightweight stateless TableProvider helper for UDTF testing with zero leaks
module QueryFlow
  class InlineRangeTable
    include TableProvider
    getter schema : Arrow::Schema

    def initialize(@schema : Arrow::Schema, @start : Int64, @stop : Int64)
    end

    def boundedness : Boundedness
      Boundedness::Bounded
    end

    def scan(projection : Array(Int32)?, filters : Array(LogicalExpr), fetch : Int64?) : ExecutionPlan
      Physical::VirtualTableExec.new("inline_range", @schema, projection, fetch) do |pool|
        vals = (@start..@stop).to_a
        Arrow::RecordBatch.new(@schema, [Arrow::Int64Array.from_values(vals, pool: pool)] of Arrow::ColumnArray)
      end
    end
  end
end
