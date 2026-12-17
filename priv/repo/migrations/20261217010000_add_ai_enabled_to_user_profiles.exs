defmodule Medoru.Repo.Migrations.AddAiEnabledToUserProfiles do
  use Ecto.Migration

  def up do
    alter table(:user_profiles) do
      add :ai_enabled, :boolean, default: false, null: false
    end
  end

  def down do
    alter table(:user_profiles) do
      remove :ai_enabled
    end
  end
end
