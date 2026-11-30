# frozen_string_literal: true

module Exceptbox
  # Turns a Ruby backtrace into structured frames:
  #   { "file", "line", "method", "in_project", "code" => { "41" => "..." } }
  #
  # File paths under the project root are sent relative to it, so a new
  # release directory (Capistrano, Kamal) doesn't change how errors group.
  module Stacktrace
    # "path/to/file.rb:12:in `method'" and Ruby 3.4's "in 'Klass#method'"
    FRAME = /\A(?<file>.+?):(?<line>\d+)(?::in [`'](?<method>.*)')?\z/
    MAX_FRAMES  = 200
    CODE_FRAMES = 10  # project frames that get source lines
    CODE_RADIUS = 4   # lines before and after
    MAX_LINE    = 200 # characters per source line

    module_function

    def frames(backtrace, config)
      root = "#{config.project_root.to_s.chomp('/')}/"
      code_left = config.send_code ? CODE_FRAMES : 0

      Array(backtrace).first(MAX_FRAMES).filter_map do |line|
        match = FRAME.match(line.to_s)
        next { "file" => line.to_s, "line" => nil, "method" => nil, "in_project" => false } unless match

        file = absolute(match[:file])
        in_project = file.start_with?(root) && !vendored?(file)
        frame = {
          "file"       => in_project ? file.delete_prefix(root) : gem_path(file),
          "line"       => match[:line].to_i,
          "method"     => match[:method],
          "in_project" => in_project
        }
        if in_project && code_left.positive?
          code = code_around(file, match[:line].to_i)
          if code
            frame["code"] = code
            code_left -= 1
          end
        end
        frame
      end
    end

    def absolute(file)
      return file if file.start_with?("/", "<") || file.match?(%r{\A[A-Za-z]:[\\/]})

      File.expand_path(file)
    end

    def vendored?(file)
      file.include?("/vendor/") || file.include?("/node_modules/") || file.include?("/gems/")
    end

    # "/usr/lib/ruby/gems/3.4.0/gems/actionpack-8.1.0/lib/x.rb" -> "actionpack-8.1.0/lib/x.rb"
    def gem_path(file)
      if (m = file.match(%r{/gems/([^/]+-\d[^/]*/.*)\z}))
        m[1]
      elsif (m = file.match(%r{/lib/ruby/\d[^/]*/(.*)\z}))
        "ruby/#{m[1]}"
      else
        file
      end
    end

    def code_around(file, line_no)
      return nil unless File.file?(file) && File.size(file) < 1_000_000

      lines = File.readlines(file)
      first = [line_no - CODE_RADIUS, 1].max
      last  = [line_no + CODE_RADIUS, lines.size].min
      (first..last).to_h { |n| [n.to_s, lines[n - 1].to_s.chomp[0, MAX_LINE]] }
    rescue StandardError
      nil
    end
  end
end
