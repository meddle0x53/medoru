defmodule MedoruWeb.Router do
  use MedoruWeb, :router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {MedoruWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug MedoruWeb.Plugs.NoCache
    plug MedoruWeb.UserAuth, :fetch_current_user
    plug MedoruWeb.Plugs.SetLocale
    plug MedoruWeb.Plugs.RequestLogger
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  # Game API pipeline - session support, no CSRF (game client sends JSON).
  pipeline :game_api do
    plug :accepts, ["json"]
    plug :fetch_session
    plug :put_secure_browser_headers
    plug MedoruWeb.UserAuth, :fetch_current_user
  end

  # QA API pipeline - has session support but no CSRF for testing
  pipeline :qa_api do
    plug :accepts, ["json"]
    plug :fetch_session
    plug :put_secure_browser_headers
  end

  pipeline :require_authenticated_user do
    plug MedoruWeb.UserAuth, :require_authenticated_user
  end

  # Word Sets routes (require authentication) - MUST come before /words/:id
  scope "/words/sets", MedoruWeb do
    pipe_through [:browser, :require_authenticated_user]

    live_session :word_sets,
      on_mount: [{MedoruWeb.UserAuth, :require_authenticated_user}] do
      live "/", WordSetLive.Index
      live "/new", WordSetLive.Form, :new
      live "/:id", WordSetLive.Show
      live "/:id/edit", WordSetLive.Form, :edit
      live "/:id/edit-words", WordSetLive.EditWords
      live "/:id/test-config", WordSetLive.TestConfig
      live "/:id/test", WordSetLive.Test
      live "/:id/cards", WordSetLive.CardGame
      live "/:id/flashcards", WordSetLive.Flashcards
    end
  end

  # Word Dictionary route (require authentication) - MUST come before /words/:id
  scope "/words/dictionary", MedoruWeb do
    pipe_through [:browser, :require_authenticated_user]

    live_session :word_dictionary,
      on_mount: [{MedoruWeb.UserAuth, :require_authenticated_user}] do
      live "/", WordDictionaryLive.Index
    end
  end

  # Word Books routes (require authentication) - MUST come before /words/:id
  scope "/words/books", MedoruWeb do
    pipe_through [:browser, :require_authenticated_user]

    live_session :word_books,
      on_mount: [{MedoruWeb.UserAuth, :require_authenticated_user}] do
      live "/", WordBookLive.Index, :index
      live "/new", WordBookLive.Form, :new
      live "/:id/edit", WordBookLive.Form, :edit
      live "/:id/edit-words", WordBookLive.EditWords, :edit_words
      live "/:id/design", WordBookLive.Design, :design
      live "/:id", WordBookLive.Show, :show
    end
  end

  # Manga routes (require authentication)
  scope "/manga", MedoruWeb do
    pipe_through [:browser, :require_authenticated_user]

    live_session :manga,
      on_mount: [{MedoruWeb.UserAuth, :require_authenticated_user}] do
      live "/", MangaLive.Index
      live "/collections/:id", MangaCollectionLive.Show
      live "/volumes/:id", MangaVolumeLive.Show
      live "/pages/:id", MangaPageLive.Show
    end
  end

  # Public routes
  scope "/", MedoruWeb do
    pipe_through :browser

    get "/", PageController, :home
    get "/not-available", PageController, :unavailable
    get "/thumbs/word_images/:name", ThumbController, :word_image

    live_session :public,
      on_mount: [{MedoruWeb.UserAuth, :default}] do
      live "/kanji", KanjiLive.Index
      live "/kanji/:id", KanjiLive.Show
      live "/radicals", RadicalLive.Index
      live "/radicals/:character", RadicalLive.Show
      live "/components", KanjiComponentsLive.Index
      live "/components/:character", KanjiComponentsLive.Show
      live "/hiragana", KanaLive.Index
      live "/hiragana/:character", KanaLive.Show
      live "/katakana", KanaLive.Index
      live "/katakana/bulgarian", BulgarianKatakanaLive.Index
      live "/katakana/bulgarian/:letter", BulgarianKatakanaLive.Show
      live "/katakana/:character", KanaLive.Show
      live "/words", WordLive.Index
      live "/words/:id", WordLive.Show
      live "/words/:id/conjugations", WordLive.Conjugations
      live "/grammars", GrammarDefinitionLive.Index
      live "/grammars/:slug", GrammarDefinitionLive.Show
      live "/word-books/:id", WordBookLive.Present
      live "/users", UsersLive.Index
      live "/users/:id/words", LearnedWordsLive.Index
      live "/users/:id/kanji", LearnedKanjiLive.Index
      live "/users/:id/grammars", LearnedGrammarsLive.Index
      live "/users/:id/kanji/practice", LearnedKanjiLive.PracticeForm
      live "/users/:id/kanji/practice/challenge", LearnedKanjiLive.PracticeChallenge
      live "/users/:id/white-board", UserWhiteBoardLive
      live "/users/:user_id/white-board/posts/:post_id", UserWhiteBoardPostLive
      live "/lessons", LessonLive.Index
      live "/lessons/:id", LessonLive.Show
      live "/tests", TestLive.Index
      live "/games", GamesLive.Index
      live "/challenges", ChallengesLive
      live "/challenges/kanji-master", KanjiMasterLive, :master
      live "/challenges/kanji-master/n5", KanjiMasterLive, :n5
      live "/challenges/kanji-master/n4", KanjiMasterLive, :n4
      live "/challenges/kanji-master/n3", KanjiMasterLive, :n3
      live "/attribution", SettingsLive.Attribution
      live "/privacy", PrivacyLive
      live "/cookies", CookiesLive
    end
  end

  # Learn routes (can be accessed anonymously but progress tracking requires auth)
  scope "/", MedoruWeb do
    pipe_through :browser

    live_session :learn,
      on_mount: [{MedoruWeb.UserAuth, :default}] do
      live "/lessons/:lesson_id/learn", LearnLive
    end
  end

  # Lesson Test routes (require authentication)
  scope "/", MedoruWeb do
    pipe_through [:browser, :require_authenticated_user]

    live_session :lesson_test,
      on_mount: [{MedoruWeb.UserAuth, :require_authenticated_user}] do
      live "/lessons/:lesson_id/test", LessonTestLive.Show
      live "/lessons/:lesson_id/test/complete", LessonTestLive.Complete
    end
  end

  # OAuth routes
  scope "/auth", MedoruWeb do
    pipe_through :browser

    get "/:provider", AuthController, :request
    get "/:provider/callback", AuthController, :callback
    post "/:provider/callback", AuthController, :callback
    delete "/logout", AuthController, :logout
  end

  # Authenticated routes
  scope "/", MedoruWeb do
    pipe_through [:browser, :require_authenticated_user]

    live_session :authenticated,
      on_mount: [{MedoruWeb.UserAuth, :require_authenticated_user}] do
      live "/dashboard", DashboardLive
      live "/notifications", NotificationsLive
      live "/messages", MessagesLive.Index
      live "/messages/new-group", MessagesLive.NewGroup
      live "/messages/:id", MessagesLive.Show
      live "/messages/:id/settings", MessagesLive.Settings
      live "/daily-review", DailyReviewLive
      live "/the-hollow-ouroboros", GameLive
    end
  end

  # Daily Test routes (require authentication)
  scope "/", MedoruWeb do
    pipe_through [:browser, :require_authenticated_user]

    live_session :daily_test,
      on_mount: [{MedoruWeb.UserAuth, :require_authenticated_user}] do
      live "/daily-test", DailyTestLive
      live "/daily-test/complete", DailyTestLive.Complete
    end

    live_session :daily_challenges,
      on_mount: [{MedoruWeb.UserAuth, :require_authenticated_user}] do
      live "/daily-challenges", DailyChallengesLive
      live "/daily-challenges/kanji", DailyKanjiTestLive
      live "/daily-challenges/cards", DailyCardGameLive
      live "/daily-challenges/radical-hunt", DailyRadicalHuntLive
    end
  end

  # Settings routes
  scope "/settings", MedoruWeb do
    pipe_through [:browser, :require_authenticated_user]

    live_session :settings,
      on_mount: [{MedoruWeb.UserAuth, :require_authenticated_user}] do
      live "/profile", SettingsLive.Profile
      live "/language", SettingsLive.Language
      live "/data-privacy", SettingsLive.DataPrivacy
      live "/blocks", SettingsLive.Blocks
      live "/chat-security", SettingsLive.ChatSecurity
      live "/chat-shortcuts", SettingsLive.ChatShortcuts
      live "/daily-test-preferences", SettingsLive.DailyTestPreferences
    end
  end

  # Public user profiles
  scope "/users", MedoruWeb do
    pipe_through :browser

    live_session :public_profiles,
      on_mount: [{MedoruWeb.UserAuth, :default}] do
      live "/:id", UserLive.Show
      live "/:id/followers", UserLive.Followers
      live "/:id/following", UserLive.Following
      live "/:id/visitors", UserLive.Visitors
    end
  end

  # Teacher routes
  scope "/teacher", MedoruWeb.Teacher do
    pipe_through [:browser, :require_authenticated_user]

    live_session :teacher,
      on_mount: [
        {MedoruWeb.UserAuth, :require_authenticated_user},
        {MedoruWeb.Plugs.Teacher, :default}
      ] do
      live "/", DashboardLive

      live "/classrooms", ClassroomLive.Index
      live "/classrooms/new", ClassroomLive.New
      live "/classrooms/:id", ClassroomLive.Show
      live "/classrooms/:id/analytics", ClassroomLive.Analytics
      live "/classrooms/:classroom_id/games/create", GameLive.New
      live "/classrooms/:classroom_id/games/new", GameLive.Form, :new
      live "/classrooms/:classroom_id/games/:id/edit", GameLive.Form, :edit
      live "/classrooms/:classroom_id/games/:id", GameLive.Show
      live "/classrooms/:classroom_id/kana-games/new", KanaGameLive.Form, :new
      live "/classrooms/:classroom_id/kana-games/:id/edit", KanaGameLive.Form, :edit
      live "/classrooms/:classroom_id/kana-games/:id", KanaGameLive.Show
      live "/classrooms/:classroom_id/kana-falling-games/new", KanaFallingGameLive.Form, :new

      live "/classrooms/:classroom_id/kana-falling-games/:id/edit",
           KanaFallingGameLive.Form,
           :edit

      live "/classrooms/:classroom_id/kana-falling-games/:id", KanaFallingGameLive.Show
      live "/classrooms/:classroom_id/kanji-falling-games/new", KanjiFallingGameLive.Form, :new

      live "/classrooms/:classroom_id/kanji-falling-games/:id/edit",
           KanjiFallingGameLive.Form,
           :edit

      live "/classrooms/:classroom_id/kanji-falling-games/:id", KanjiFallingGameLive.Show
      live "/classrooms/:classroom_id/words-falling-games/new", WordsFallingGameLive.Form, :new

      live "/classrooms/:classroom_id/words-falling-games/:id/edit",
           WordsFallingGameLive.Form,
           :edit

      live "/classrooms/:classroom_id/words-falling-games/:id", WordsFallingGameLive.Show
      live "/classrooms/:classroom_id/radical-hunt-games/new", RadicalHuntGameLive.Form, :new

      live "/classrooms/:classroom_id/radical-hunt-games/:id/edit",
           RadicalHuntGameLive.Form,
           :edit

      live "/classrooms/:classroom_id/radical-hunt-games/:id", RadicalHuntGameLive.Show
      live "/classrooms/:id/generate-vocabulary-test", ClassroomLive.GenerateVocabularyTest
      live "/classrooms/:id/generate-kanji-drawing-test", ClassroomLive.GenerateKanjiDrawingTest

      live "/tests", TestLive.Index
      live "/tests/new", TestLive.New
      live "/tests/:id", TestLive.Show
      live "/tests/:id/edit", TestLive.Edit
      live "/tests/:id/publish", TestLive.Publish

      live "/custom-lessons", CustomLessonLive.Index
      live "/custom-lessons/new", CustomLessonLive.New
      live "/custom-lessons/from-image", CustomLessonLive.FromImage
      live "/custom-lessons/:id/edit", CustomLessonLive.Edit
      live "/custom-lessons/:id/publish", CustomLessonLive.Publish

      live "/grammar-lessons", GrammarLessonLive.Index
      live "/grammar-lessons/new", GrammarLessonLive.Form, :new
      live "/grammar-lessons/from-image", GrammarLessonLive.FromImage
      live "/grammar-lessons/:id/edit", GrammarLessonLive.Form, :edit
    end
  end

  # Teacher preview routes (need full module path)
  scope "/teacher", MedoruWeb do
    pipe_through [:browser, :require_authenticated_user]

    live_session :teacher_preview,
      on_mount: [
        {MedoruWeb.UserAuth, :require_authenticated_user},
        {MedoruWeb.Plugs.Teacher, :default}
      ] do
      live "/custom-lessons/:lesson_id/preview", ClassroomLive.CustomLesson, :preview
    end
  end

  # Student classroom routes (auth required)
  scope "/classrooms", MedoruWeb do
    pipe_through [:browser, :require_authenticated_user]

    live_session :classrooms,
      on_mount: [{MedoruWeb.UserAuth, :require_authenticated_user}] do
      live "/", ClassroomLive.Index
      live "/join", ClassroomLive.Join
      live "/:id", ClassroomLive.Show
      live "/:id/rankings", ClassroomLive.Rankings
      live "/:id/tests/:test_id/preview", Teacher.ClassroomLive.TestPreview
    end
  end

  # Classroom media management (teacher-only, enforced in the controller)
  scope "/classrooms", MedoruWeb do
    pipe_through [:browser, :require_authenticated_user]

    get "/:id/media/download", ClassroomMediaController, :download
    post "/:id/media/delete_all", ClassroomMediaController, :delete_all
  end

  # Public classroom content routes (allow anonymous for featured classroom)
  scope "/classrooms", MedoruWeb do
    pipe_through :browser

    live_session :public_classroom_content,
      on_mount: [{MedoruWeb.UserAuth, :default}] do
      live "/:id/tests/:test_id", ClassroomLive.Test
      live "/:id/tests/:test_id/results", ClassroomLive.TestResults
      live "/:id/custom-lessons/:lesson_id", ClassroomLive.CustomLesson
      live "/:id/custom-lessons/:lesson_id/test", ClassroomLive.CustomLessonTest
      live "/:id/custom-lessons/:lesson_id/complete", ClassroomLive.CustomLessonComplete
      live "/:classroom_id/games/:game_id", ClassroomGameLive.Play
      live "/:classroom_id/games/:game_id/rankings", ClassroomGameLive.Rankings
      live "/:classroom_id/kana-falling-games/:game_id", KanaFallingGameLive.Play
      live "/:classroom_id/kanji-falling-games/:game_id", KanjiFallingGameLive.Play
      live "/:classroom_id/words-falling-games/:game_id", WordsFallingGameLive.Play
      live "/:classroom_id/radical-hunt-games/:game_id", RadicalHuntGameLive.Play
    end
  end

  # Moderator routes
  scope "/moderator", MedoruWeb.Moderator do
    pipe_through [:browser, :require_authenticated_user]

    live_session :moderator,
      on_mount: [
        {MedoruWeb.UserAuth, :require_authenticated_user},
        {MedoruWeb.Plugs.Moderator, :default}
      ] do
      live "/", DashboardLive
    end
  end

  # Moderator content management (duplicated admin LiveViews with moderator paths)
  scope "/moderator", MedoruWeb.Moderator do
    pipe_through [:browser, :require_authenticated_user]

    live_session :moderator_content,
      on_mount: [
        {MedoruWeb.UserAuth, :require_authenticated_user},
        {MedoruWeb.Plugs.Moderator, :default}
      ] do
      live "/kanji", KanjiLive.Index
      live "/kanji/new", KanjiLive.Form, :new
      live "/kanji/:id/edit", KanjiLive.Form, :edit

      live "/words", WordLive.Index
      live "/words/new", WordLive.Form, :new
      live "/words/:id/edit", WordLive.Form, :edit

      live "/grammars", GrammarDefinitionLive.Index
      live "/grammars/new", GrammarDefinitionLive.Form, :new
      live "/grammars/:id/edit", GrammarDefinitionLive.Form, :edit
    end
  end

  # Admin routes
  scope "/admin", MedoruWeb.Admin do
    pipe_through [:browser, :require_authenticated_user]

    live_session :admin,
      on_mount: [
        {MedoruWeb.UserAuth, :require_authenticated_user},
        {MedoruWeb.Plugs.Admin, :default}
      ] do
      live "/", DashboardLive

      live "/users", UserLive.Index
      live "/users/:id/edit", UserLive.Edit

      live "/kanji", KanjiLive.Index
      live "/kanji/new", KanjiLive.Form, :new
      live "/kanji/:id/edit", KanjiLive.Form, :edit

      live "/words", WordLive.Index
      live "/words/new", WordLive.Form, :new
      live "/words/:id/edit", WordLive.Form, :edit

      live "/lessons", LessonLive.Index
      live "/lessons/new", LessonLive.Form, :new
      live "/lessons/:id/edit", LessonLive.Form, :edit

      live "/classrooms", ClassroomLive.Index
      live "/classrooms/:id", ClassroomLive.Show

      live "/tests", TestLive.Index
      live "/games", GameLive.Index
      live "/custom-lessons", CustomLessonLive.Index

      live "/grammar-forms", GrammarFormLive.Index
      live "/grammar-forms/new", GrammarFormLive.Form, :new
      live "/grammar-forms/:id/edit", GrammarFormLive.Form, :edit

      live "/grammars", GrammarDefinitionLive.Index
      live "/grammars/new", GrammarDefinitionLive.Form, :new
      live "/grammars/:id/edit", GrammarDefinitionLive.Form, :edit

      live "/word-classes", WordClassLive.Index
      live "/word-classes/new", WordClassLive.Form, :new
      live "/word-classes/:id", WordClassLive.Show
      live "/word-classes/:id/edit", WordClassLive.Form, :edit

      live "/tags", TagLive.Index
      live "/tags/new", TagLive.Form, :new
      live "/tags/:id/edit", TagLive.Form, :edit

      live "/game", GameLive
    end

    # Non-LiveView admin actions
    post "/users/:id/impersonate", UserController, :impersonate
    post "/users/stop-impersonation", UserController, :stop_impersonation
  end

  # Push notification subscription API
  scope "/api", MedoruWeb do
    pipe_through [:browser, :require_authenticated_user]

    post "/push-subscribe", PushSubscriptionController, :create
    delete "/push-subscribe", PushSubscriptionController, :delete
    get "/kanji-preview/:character", KanjiPreviewController, :show
    get "/word-preview/:text", WordPreviewController, :show
    get "/grammar-preview/:text", GrammarPreviewController, :show
    get "/link-preview", LinkPreviewController, :show
    post "/chat/uploads", ChatUploadController, :create
  end

  # Game client API
  scope "/api/game", MedoruWeb do
    pipe_through [:game_api, :require_authenticated_user]

    get "/user-data", GameApiController, :user_data
    post "/run-result", GameApiController, :run_result
    get "/save", GameApiController, :load_save
    post "/save", GameApiController, :save_save
  end

  # Public API v1
  scope "/api/v1", MedoruWeb do
    pipe_through :api

    get "/health", Api.V1.HealthController, :health
    get "/health/db", Api.V1.HealthController, :db_health

    get "/kanji", Api.V1.KanjiController, :index
    get "/kanji/character/:character", Api.V1.KanjiController, :show

    get "/openapi.json", Api.V1.OpenApiController, :spec
  end

  scope "/api/v1" do
    pipe_through :api

    forward "/docs", OpenApiSpex.Plug.SwaggerUI, path: "/api/v1/openapi.json"
  end

  # Other scopes may use custom stacks.
  # scope "/api", MedoruWeb do
  #   pipe_through :api
  # end

  # Enable LiveDashboard and Swoosh mailbox preview in development
  if Application.compile_env(:medoru, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can add your own admin authentication plug here.
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: MedoruWeb.Telemetry
      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end

  # QA Routes - Only available in QA environment
  if Application.compile_env(:medoru, :qa_mode, false) do
    scope "/qa", MedoruWeb.QA do
      pipe_through :browser

      get "/bypass", BypassController, :index
      post "/bypass/login", BypassController, :login
      post "/bypass/logout", BypassController, :logout
    end

    scope "/qa", MedoruWeb.QA do
      pipe_through :qa_api

      post "/bypass/api/login", BypassController, :api_login
      get "/bypass/api/users", BypassController, :list_users
      get "/health", BypassController, :health
      delete "/api/daily-test", BypassController, :delete_daily_test
      delete "/api/daily-challenges", BypassController, :reset_daily_challenges
    end
  end
end
