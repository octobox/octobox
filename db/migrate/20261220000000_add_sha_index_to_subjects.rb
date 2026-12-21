class AddShaIndexToSubjects < ActiveRecord::Migration[7.1]
  disable_ddl_transaction!

  def up
    # A build cancelled by statement_timeout leaves an invalid index behind.
    timeout = select_value('SHOW statement_timeout')
    execute 'SET statement_timeout = 0'
    # An interrupted build leaves an invalid index that blocks the retry.
    execute 'DROP INDEX CONCURRENTLY IF EXISTS index_subjects_on_sha'
    add_index :subjects, :sha, algorithm: :concurrently
  ensure
    execute "SET statement_timeout = #{quote(timeout)}" if timeout
  end

  def down
    remove_index :subjects, :sha, algorithm: :concurrently
  end
end
