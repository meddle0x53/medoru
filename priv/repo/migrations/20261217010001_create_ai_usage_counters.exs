defmodule Medoru.Repo.Migrations.CreateAiUsageCounters do
  use Ecto.Migration

  def up do
    create table(:ai_usage_counters, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :day, :date, null: false
      add :count, :integer, default: 0, null: false
    end

    create unique_index(:ai_usage_counters, [:user_id, :day])
  end

  def down do
    drop table(:ai_usage_counters)
  end
end
