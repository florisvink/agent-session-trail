class AgentTrail < Formula
  desc "Browse the chats of your AI agents (Copilot, Claude Code, Hermes) in one window"
  homepage "https://github.com/florisvink/agent-session-trail"
  head "https://github.com/florisvink/agent-session-trail.git", branch: "main"

  depends_on macos: :sequoia

  def install
    ENV["SWIFT_BUILD_FLAGS"] = "--disable-sandbox"
    system "./scripts/build-app.sh"
    prefix.install "build/Agent Trail.app"
    (bin/"agent-trail").write <<~SH
      #!/bin/bash
      exec "#{opt_prefix}/Agent Trail.app/Contents/MacOS/AgentTrail" "$@"
    SH
  end

  def caveats
    <<~EOS
      Start from Terminal:
        agent-trail &
      Or open the app bundle:
        open "#{opt_prefix}/Agent Trail.app"
      Optionally link it into ~/Applications:
        ln -sf "#{opt_prefix}/Agent Trail.app" ~/Applications/
      Update to the latest commit:
        brew upgrade --fetch-HEAD agent-trail
    EOS
  end

  test do
    assert_path_exists prefix/"Agent Trail.app/Contents/MacOS/AgentTrail"
  end
end
