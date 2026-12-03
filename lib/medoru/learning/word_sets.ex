defmodule Medoru.Learning.WordSets do
  @moduledoc """
  Context module for Word Sets - user-created collections of words.

  Provides CRUD operations, word management, and practice test integration.
  """

  import Ecto.Query
  alias Medoru.Repo
  alias Medoru.Accounts
  alias Medoru.Learning.{UserProgress, WordSet, WordSetCardGame, WordSetShare, WordSetWord}
  alias Medoru.Content.Word
  alias Medoru.Notifications
  alias Medoru.Social
  alias Medoru.Tests

  @max_words WordSet.max_words()

  @word_type_strings ~w(noun verb adjective adverb particle pronoun counter expression other)
  @max_learned_set_size 55

  @doc """
  Returns a paginated list of word sets for a user.

  ## Options
    * `:page` - Page number (default: 1)
    * `:per_page` - Items per page (default: 20)
    * `:search` - Filter by name (case-insensitive partial match)
    * `:sort_by` - Sort field: `:name`, `:inserted_at` (default: `:inserted_at`)
    * `:sort_order` - Sort order: `:asc`, `:desc` (default: `:desc`)
  """
  def list_user_word_sets(user_id, opts \\ []) do
    page = Keyword.get(opts, :page, 1)
    per_page = Keyword.get(opts, :per_page, 20)
    search = Keyword.get(opts, :search)
    sort_by = Keyword.get(opts, :sort_by, :inserted_at)
    sort_order = Keyword.get(opts, :sort_order, :desc)

    query =
      from(ws in WordSet,
        where: ws.user_id == ^user_id,
        preload: [:practice_test]
      )

    # Apply search filter
    query =
      if search && search != "" do
        search_term = "%#{search}%"
        from(ws in query, where: ilike(ws.name, ^search_term))
      else
        query
      end

    # Apply sorting
    query =
      case {sort_by, sort_order} do
        {:name, :asc} -> from(ws in query, order_by: [asc: ws.name])
        {:name, :desc} -> from(ws in query, order_by: [desc: ws.name])
        {:inserted_at, :asc} -> from(ws in query, order_by: [asc: ws.inserted_at])
        {:inserted_at, :desc} -> from(ws in query, order_by: [desc: ws.inserted_at])
        _ -> from(ws in query, order_by: [desc: ws.inserted_at])
      end

    # Get total count
    total_count = Repo.aggregate(query, :count, :id)

    # Get paginated results
    word_sets =
      query
      |> limit(^per_page)
      |> offset(^((page - 1) * per_page))
      |> Repo.all()

    total_pages = max(1, ceil(total_count / per_page))

    %{
      word_sets: word_sets,
      total_count: total_count,
      total_pages: total_pages
    }
  end

  @doc """
  Gets a single word set with preloaded words.

  Raises `Ecto.NoResultsError` if the word set does not exist.
  """
  def get_word_set!(id) do
    WordSet
    |> Repo.get!(id)
    |> Repo.preload(word_set_words: [word: [:word_kanjis]], practice_test: [test_steps: []])
  end

  @doc """
  Gets a word set with paginated words.
  """
  def get_word_set_with_words_paginated(id, opts \\ []) do
    page = Keyword.get(opts, :page, 1)
    per_page = Keyword.get(opts, :per_page, 30)
    word_type = Keyword.get(opts, :word_type)

    word_set =
      WordSet
      |> Repo.get!(id)
      |> Repo.preload(:practice_test)

    # Get paginated words with optional word_type filter
    words_query =
      from(w in Word,
        join: wsw in WordSetWord,
        on: wsw.word_id == w.id,
        where: wsw.word_set_id == ^id,
        order_by: [asc: wsw.position],
        preload: [:word_kanjis]
      )

    # Apply word_type filter if specified
    words_query =
      if word_type do
        from(w in words_query, where: w.word_type == ^word_type)
      else
        words_query
      end

    total_count = Repo.aggregate(words_query, :count, :id)

    words =
      words_query
      |> limit(^per_page)
      |> offset(^((page - 1) * per_page))
      |> Repo.all()

    total_pages = max(1, ceil(total_count / per_page))

    {word_set, %{words: words, total_count: total_count, total_pages: total_pages}}
  end

  @doc """
  Returns all words of a word set, ordered by position.
  """
  def list_words_for_set(id) do
    Repo.all(
      from(w in Word,
        join: wsw in WordSetWord,
        on: wsw.word_id == w.id,
        where: wsw.word_set_id == ^id,
        order_by: [asc: wsw.position],
        preload: [:word_kanjis]
      )
    )
  end

  @doc """
  Returns the IDs of word sets owned by the given user that contain the given word.
  """
  def list_word_set_ids_for_word(user_id, word_id) do
    WordSetWord
    |> join(:inner, [wsw], ws in assoc(wsw, :word_set))
    |> where([wsw, ws], wsw.word_id == ^word_id and ws.user_id == ^user_id)
    |> select([wsw, _ws], wsw.word_set_id)
    |> Repo.all()
  end

  @doc """
  Creates a new word set.
  """
  def create_word_set(attrs) do
    %WordSet{}
    |> WordSet.changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Updates a word set.
  """
  def update_word_set(%WordSet{} = word_set, attrs) do
    word_set
    |> WordSet.changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Deletes a word set and its associated practice test (hard delete).
  """
  def delete_word_set(%WordSet{} = word_set) do
    # Delete associated test first if exists
    if word_set.practice_test_id do
      case Tests.get_test(word_set.practice_test_id) do
        nil -> :ok
        test -> Tests.delete_test(test)
      end
    end

    # Delete word set (cascades to word_set_words)
    Repo.delete(word_set)
  end

  @doc """
  Adds a word to a word set.

  Returns `{:error, :max_words_reached}` if the set already has 100 words.
  """
  def add_word_to_set(%WordSet{} = word_set, word_id) do
    if word_set.word_count >= @max_words do
      {:error, :max_words_reached}
    else
      # Get next position
      max_position =
        from(wsw in WordSetWord,
          where: wsw.word_set_id == ^word_set.id,
          select: max(wsw.position)
        )
        |> Repo.one() || 0

      attrs = %{
        word_set_id: word_set.id,
        word_id: word_id,
        position: max_position + 1
      }

      Repo.transaction(fn ->
        # Insert word
        {:ok, _} =
          %WordSetWord{}
          |> WordSetWord.changeset(attrs)
          |> Repo.insert()

        # Update word count
        {:ok, updated_set} =
          word_set
          |> WordSet.update_word_count_changeset(word_set.word_count + 1)
          |> Repo.update()

        updated_set
      end)
    end
  end

  @doc """
  Removes a word from a word set.
  """
  def remove_word_from_set(%WordSet{} = word_set, word_id) do
    Repo.transaction(fn ->
      # Delete the word association
      {deleted, _} =
        from(wsw in WordSetWord,
          where: wsw.word_set_id == ^word_set.id and wsw.word_id == ^word_id
        )
        |> Repo.delete_all()

      if deleted > 0 do
        # Update word count
        {:ok, updated_set} =
          word_set
          |> WordSet.update_word_count_changeset(word_set.word_count - 1)
          |> Repo.update()

        # Reorder remaining words to fill gap
        reorder_words_sequential(word_set.id)

        updated_set
      else
        word_set
      end
    end)
  end

  @doc """
  Reorders words in a word set by their IDs.

  Takes a list of word IDs in the desired order.
  """
  def reorder_words(word_set_id, word_ids) do
    Repo.transaction(fn ->
      word_ids
      |> Enum.with_index()
      |> Enum.each(fn {word_id, index} ->
        from(wsw in WordSetWord,
          where: wsw.word_set_id == ^word_set_id and wsw.word_id == ^word_id
        )
        |> Repo.update_all(set: [position: index])
      end)
    end)
  end

  @doc """
  Creates a practice test for a word set.

  ## Options
    * `:step_types` - List of step types to include (required)
    * `:max_steps_per_word` - Max questions per word (1-5, default: 3)
    * `:distractor_count` - Number of distractors per question (default: 3)
  """
  def create_practice_test(%WordSet{} = word_set, opts \\ []) do
    step_types = Keyword.fetch!(opts, :step_types)
    max_steps_per_word = Keyword.get(opts, :max_steps_per_word, 3)
    distractor_count = Keyword.get(opts, :distractor_count, 3)

    # Delete existing test if present
    if word_set.practice_test_id do
      case Tests.get_test(word_set.practice_test_id) do
        nil -> :ok
        old_test -> Tests.delete_test(old_test)
      end
    end

    # Load words for the set
    words =
      from(w in Word,
        join: wsw in WordSetWord,
        on: wsw.word_id == w.id,
        where: wsw.word_set_id == ^word_set.id,
        order_by: [asc: wsw.position],
        preload: [word_kanjis: :kanji]
      )
      |> Repo.all()

    # Generate test using WordSetTestGenerator
    Medoru.Tests.WordSetTestGenerator.generate_test(word_set, words,
      step_types: step_types,
      max_steps_per_word: max_steps_per_word,
      distractor_count: distractor_count
    )
  end

  @doc """
  Deletes the practice test associated with a word set (hard delete).
  """
  def delete_practice_test(%WordSet{} = word_set) do
    if word_set.practice_test_id do
      case Tests.get_test(word_set.practice_test_id) do
        nil ->
          {:ok, word_set}

        test ->
          Repo.transaction(fn ->
            {:ok, _} = Tests.delete_test(test)

            word_set
            |> WordSet.associate_test_changeset(nil)
            |> Repo.update!()
          end)
      end
    else
      {:ok, word_set}
    end
  end

  @max_card_game_pairs 10
  @min_card_game_words 4

  @doc """
  Creates a memory card game for a word set.

  Snapshots the first min(10, word_count) words of the set (in the set's word
  order) so later edits to the set do not affect the game.

  Returns `{:error, :already_exists}` if the set already has a game, or
  `{:error, :not_enough_words}` if the set has fewer than 4 words.
  """
  def create_card_game_for_set(%WordSet{} = word_set, %Accounts.User{} = user) do
    cond do
      get_card_game_for_set(word_set.id) ->
        {:error, :already_exists}

      word_set.word_count < @min_card_game_words ->
        {:error, :not_enough_words}

      true ->
        words =
          from(w in Word,
            join: wsw in WordSetWord,
            on: wsw.word_id == w.id,
            where: wsw.word_set_id == ^word_set.id,
            order_by: [asc: wsw.position]
          )
          |> Repo.all()
          |> Enum.take(@max_card_game_pairs)
          |> Enum.map(fn word ->
            %{
              "id" => word.id,
              "text" => word.text,
              "reading" => word.reading,
              "meaning" => word.meaning,
              "translations" => word.translations,
              "image_path" => word.image_path
            }
          end)

        %WordSetCardGame{}
        |> WordSetCardGame.changeset(%{
          word_set_id: word_set.id,
          user_id: user.id,
          words: words
        })
        |> Repo.insert()
    end
  end

  @doc """
  Fills in `:image_path` for word snapshots created before that key was
  snapshotted. Snapshots that already contain the key are left untouched.
  """
  def with_snapshot_image_paths(words) do
    ids = Enum.map(words, & &1.id)

    paths =
      from(w in Word, where: w.id in ^ids, select: {w.id, w.image_path})
      |> Repo.all()
      |> Map.new()

    Enum.map(words, fn word ->
      if Map.has_key?(word, :image_path) do
        word
      else
        Map.put(word, :image_path, Map.get(paths, word.id))
      end
    end)
  end

  @doc """
  Gets the memory card game for a word set, or nil.
  """
  def get_card_game_for_set(word_set_id) do
    Repo.get_by(WordSetCardGame, word_set_id: word_set_id)
  end

  @doc """
  Deletes a word set memory card game (hard delete).

  Only the word set owner may delete the game.
  """
  def delete_card_game(%WordSetCardGame{} = card_game, user) do
    word_set = Repo.get(WordSet, card_game.word_set_id)

    if word_set && word_set.user_id == user.id && card_game.user_id == user.id do
      Repo.delete(card_game)
    else
      {:error, :not_authorized}
    end
  end

  @doc """
  Creates a new word set from a custom lesson's words.
  The word set name and description are copied from the lesson.
  Duplicate words are skipped (only unique word_ids are added).

  Returns {:ok, word_set} on success, {:error, reason} on failure.
  """
  def create_word_set_from_lesson(user_id, lesson_id) do
    lesson = Medoru.Content.get_custom_lesson!(lesson_id)
    lesson_words = Medoru.Content.list_lesson_words(lesson_id)

    if lesson_words == [] do
      {:error, :no_words_in_lesson}
    else
      word_set_attrs = %{
        name: lesson.title,
        description: lesson.description || "",
        user_id: user_id,
        word_count: 0
      }

      Repo.transaction(fn ->
        {:ok, word_set} = create_word_set(word_set_attrs)

        # Get unique word IDs
        word_ids =
          lesson_words
          |> Enum.map(& &1.word_id)
          |> Enum.uniq()

        # Batch insert all words at once
        now = DateTime.utc_now()

        word_set_words =
          Enum.with_index(word_ids, fn word_id, index ->
            %{
              word_set_id: word_set.id,
              word_id: word_id,
              position: index,
              inserted_at: now,
              updated_at: now
            }
          end)

        {inserted_count, _} = Repo.insert_all(WordSetWord, word_set_words)

        # Update word count
        word_set
        |> WordSet.update_word_count_changeset(inserted_count)
        |> Repo.update!()
      end)
    end
  end

  @doc """
  Counts the user's learned words matching the given filters.

  `word_types` is a list of strings (e.g. `["noun", "verb"]`); empty or nil means all.
  `levels` is a list of integers (1..5); empty or nil means all.
  """
  def count_learned_words_matching(user_id, word_types \\ [], levels \\ []) do
    user_id
    |> learned_words_query(word_types, levels)
    |> select([_up, w], count(w.id))
    |> Repo.one()
  end

  @doc """
  Lists the user's latest N learned words matching the given filters,
  most recently learned first.

  `word_types` is a list of strings; empty or nil means all.
  `levels` is a list of integers (1..5); empty or nil means all.
  """
  def list_latest_learned_words(user_id, n, word_types \\ [], levels \\ []) do
    user_id
    |> learned_words_query(word_types, levels)
    |> select([_up, w], w)
    |> order_by([up, _w], desc: up.inserted_at)
    |> limit(^max(n, 1))
    |> Repo.all()
  end

  defp learned_words_query(user_id, word_types, levels) do
    query =
      from(up in UserProgress,
        join: w in Word,
        on: w.id == up.word_id,
        where: up.user_id == ^user_id and not is_nil(up.word_id)
      )

    types = Enum.filter(List.wrap(word_types), &(&1 in @word_type_strings))
    levels = Enum.filter(List.wrap(levels), &(&1 in 1..5))

    query =
      if types != [] do
        where(query, [_up, w], w.word_type in ^Enum.map(types, &String.to_existing_atom/1))
      else
        query
      end

    if levels != [] do
      where(query, [_up, w], w.difficulty in ^levels)
    else
      query
    end
  end

  @doc """
  Creates a word set from the user's latest N learned words matching the filters.

  ## Options
    * `:name` - Set name (default: "Learned Words — <today's date>")
    * `:description` - Set description (default: "")
    * `:n` - Number of words to take (clamped to 1..min(55, matching count))
    * `:word_types` - List of word type strings; empty/nil = no type filtering
    * `:levels` - List of JLPT levels (1..5); empty/nil = no level filtering

  Returns `{:error, :no_matching_words}` when nothing matches, or
  `{:error, changeset}` if the set insert fails.
  """
  def create_word_set_from_learned_words(user, attrs) do
    word_types = List.wrap(attrs[:word_types])
    levels = List.wrap(attrs[:levels])
    matching_count = count_learned_words_matching(user.id, word_types, levels)

    if matching_count == 0 do
      {:error, :no_matching_words}
    else
      max_n = min(@max_learned_set_size, matching_count)
      n = attrs[:n] |> to_int() |> clamp(1, max_n)

      name =
        case attrs[:name] do
          nil -> ""
          name -> String.trim(to_string(name))
        end

      name = if name == "", do: default_learned_set_name(), else: name

      words = list_latest_learned_words(user.id, n, word_types, levels)

      word_set_attrs = %{
        name: name,
        description: attrs[:description] || "",
        user_id: user.id,
        word_count: 0
      }

      Repo.transaction(fn ->
        {:ok, word_set} = create_word_set(word_set_attrs)

        now = DateTime.utc_now()

        word_set_words =
          Enum.with_index(words, fn word, index ->
            %{
              word_set_id: word_set.id,
              word_id: word.id,
              position: index,
              inserted_at: now,
              updated_at: now
            }
          end)

        {inserted_count, _} = Repo.insert_all(WordSetWord, word_set_words)

        word_set
        |> WordSet.update_word_count_changeset(inserted_count)
        |> Repo.update!()
      end)
    end
  end

  defp default_learned_set_name do
    "Learned Words — #{Date.utc_today()}"
  end

  defp to_int(n) when is_integer(n), do: n

  defp to_int(n) when is_binary(n) do
    case Integer.parse(n) do
      {int, _} -> int
      :error -> 0
    end
  end

  defp to_int(_), do: 0

  defp clamp(_n, min, max) when max < min, do: min
  defp clamp(n, min, max), do: n |> max(min) |> min(max)

  @doc """
  Searches user's word sets by name for copying words.
  Excludes the specified word set from results.
  Returns up to 5 results, with exact matches first, then partial matches.
  """
  def search_word_sets_for_copy(user_id, exclude_word_set_id, search_term) do
    search_pattern = "%#{search_term}%"

    # Get exact matches first (case-insensitive)
    exact_matches =
      from(ws in WordSet,
        where: ws.user_id == ^user_id,
        where: ws.id != ^exclude_word_set_id,
        where: ilike(ws.name, ^search_term),
        limit: 5
      )
      |> Repo.all()

    # If we have less than 5, get partial matches
    if length(exact_matches) < 5 do
      remaining = 5 - length(exact_matches)
      exclude_ids = [exclude_word_set_id | Enum.map(exact_matches, & &1.id)]

      partial_matches =
        from(ws in WordSet,
          where: ws.user_id == ^user_id,
          where: ws.id not in ^exclude_ids,
          where: ilike(ws.name, ^search_pattern),
          limit: ^remaining
        )
        |> Repo.all()

      exact_matches ++ partial_matches
    else
      exact_matches
    end
  end

  @doc """
  Gets a single word set share.
  """
  def get_word_set_share(id) do
    Repo.get(WordSetShare, id)
  end

  @doc """
  Lists pending word set shares received by a user.
  """
  def list_pending_received_word_set_shares(user_id) do
    WordSetShare
    |> where([s], s.recipient_id == ^user_id and s.status == "pending")
    |> preload([:word_set, sender: [:profile]])
    |> order_by([s], desc: s.inserted_at)
    |> Repo.all()
  end

  @doc """
  Shares a word set with another user.

  Requirements:
  - The sender must own the word set.
  - The sender and recipient must be mutual followers.
  - There must not already be a pending share for the same word set/recipient.

  On success, creates a notification for the recipient.
  """
  def share_word_set(sender_id, word_set_id, recipient_id) do
    word_set = get_word_set!(word_set_id)

    cond do
      word_set.user_id != sender_id ->
        {:error, :not_owner}

      not Social.mutual_followers?(sender_id, recipient_id) ->
        {:error, :not_mutual}

      true ->
        existing_pending =
          WordSetShare
          |> where(
            [s],
            s.word_set_id == ^word_set_id and
              s.sender_id == ^sender_id and
              s.recipient_id == ^recipient_id and
              s.status == "pending"
          )
          |> Repo.exists?()

        if existing_pending do
          {:error, :already_shared}
        else
          Repo.transaction(fn ->
            {:ok, share} =
              %WordSetShare{}
              |> WordSetShare.changeset(%{
                word_set_id: word_set_id,
                sender_id: sender_id,
                recipient_id: recipient_id,
                status: "pending"
              })
              |> Repo.insert()

            sender = Accounts.get_user_with_profile(sender_id) || Accounts.get_user!(sender_id)
            sender_name = (sender.profile && sender.profile.display_name) || sender.name

            Notifications.create_notification(%{
              user_id: recipient_id,
              type: "word_set_share",
              title: "#{sender_name} wants to share a word set",
              message: "#{sender_name} wants to share '#{word_set.name}' with you",
              data: %{
                "share_id" => share.id,
                "sender_id" => sender_id,
                "sender_name" => sender_name,
                "word_set_id" => word_set_id,
                "word_set_name" => word_set.name
              }
            })

            share
          end)
        end
    end
  end

  @doc """
  Accepts a word set share.

  Copies the word set (name, description, and words) to the recipient's account.
  Does not copy the practice test.
  """
  def accept_word_set_share(share_id, recipient_id) do
    share =
      WordSetShare
      |> Repo.get!(share_id)
      |> Repo.preload(word_set: [word_set_words: :word])

    if share.recipient_id != recipient_id do
      {:error, :not_recipient}
    else
      Repo.transaction(fn ->
        source = share.word_set

        {:ok, new_set} =
          create_word_set(%{
            name: source.name,
            description: source.description,
            user_id: recipient_id,
            word_count: 0
          })

        word_set_words =
          source.word_set_words
          |> Enum.sort_by(& &1.position)
          |> Enum.with_index(fn wsw, index ->
            %{
              word_set_id: new_set.id,
              word_id: wsw.word_id,
              position: index,
              inserted_at: DateTime.utc_now(),
              updated_at: DateTime.utc_now()
            }
          end)

        {inserted_count, _} = Repo.insert_all(WordSetWord, word_set_words)

        {:ok, new_set} =
          new_set
          |> WordSet.update_word_count_changeset(inserted_count)
          |> Repo.update()

        share
        |> WordSetShare.status_changeset("accepted")
        |> Repo.update!()

        new_set
      end)
    end
  end

  @doc """
  Cancels (declines) a word set share.
  """
  def cancel_word_set_share(share_id, recipient_id) do
    share = Repo.get!(WordSetShare, share_id)

    if share.recipient_id != recipient_id do
      {:error, :not_recipient}
    else
      share
      |> WordSetShare.status_changeset("cancelled")
      |> Repo.update()
    end
  end

  @doc """
  Deletes a word set share.

  Used when the recipient declines the share or deletes the notification,
  so the share does not become an invisible pending request.
  """
  def delete_word_set_share(share_id, recipient_id) do
    share = Repo.get!(WordSetShare, share_id)

    if share.recipient_id != recipient_id do
      {:error, :not_recipient}
    else
      Repo.delete(share)
    end
  end

  @doc """
  Copies words from source word set to target word set.
  Validates that combined unique words don't exceed max limit.
  Skips duplicate words (already in target).

  Returns {:ok, target_word_set} on success,
  {:error, :would_overflow} if max words would be exceeded,
  or {:error, reason} on other failures.
  """
  def copy_words_to_word_set(source_word_set_id, target_word_set_id) do
    _source = get_word_set!(source_word_set_id)
    target = get_word_set!(target_word_set_id)

    # Get word IDs from both sets
    source_word_ids = get_word_set_word_ids(source_word_set_id)
    target_word_ids = get_word_set_word_ids(target_word_set_id)

    # Calculate unique words after merge
    combined_unique = Enum.uniq(source_word_ids ++ target_word_ids)
    new_total = length(combined_unique)

    if new_total > @max_words do
      {:error, :would_overflow}
    else
      # Find words to copy (those in source but not in target)
      words_to_copy = source_word_ids -- target_word_ids

      if words_to_copy == [] do
        {:ok, target}
      else
        # Get current max position in target (default to 0 like add_word_to_set)
        max_position = get_max_position(target_word_set_id) || 0

        now = DateTime.utc_now()

        # Prepare batch insert with positions continuing from target
        word_set_words =
          Enum.with_index(words_to_copy, fn word_id, index ->
            %{
              word_set_id: target_word_set_id,
              word_id: word_id,
              position: max_position + index + 1,
              inserted_at: now,
              updated_at: now
            }
          end)

        # Insert with on_conflict: :nothing to skip duplicates
        {_inserted_count, _} =
          Repo.insert_all(WordSetWord, word_set_words, on_conflict: :nothing)

        # Update target word count
        target
        |> WordSet.update_word_count_changeset(new_total)
        |> Repo.update!()

        {:ok, Repo.get!(WordSet, target_word_set_id)}
      end
    end
  end

  # Get all word IDs for a word set
  defp get_word_set_word_ids(word_set_id) do
    from(wsw in WordSetWord,
      where: wsw.word_set_id == ^word_set_id,
      select: wsw.word_id
    )
    |> Repo.all()
  end

  # Get max position in word set
  defp get_max_position(word_set_id) do
    from(wsw in WordSetWord,
      where: wsw.word_set_id == ^word_set_id,
      select: max(wsw.position)
    )
    |> Repo.one()
  end

  # Helper to reorder words sequentially (0, 1, 2, ...)
  defp reorder_words_sequential(word_set_id) do
    word_set_words =
      from(wsw in WordSetWord,
        where: wsw.word_set_id == ^word_set_id,
        order_by: [asc: wsw.position]
      )
      |> Repo.all()

    word_set_words
    |> Enum.with_index()
    |> Enum.each(fn {wsw, index} ->
      wsw
      |> WordSetWord.reorder_changeset(index)
      |> Repo.update!()
    end)
  end
end
