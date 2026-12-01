require "cgi"

module Polyrun
  module Legacy
    module Table
      HTML_STYLE = "body{font:1rem system-ui,sans-serif;line-height:1.45;margin:1.25rem;color:#1b2635;background:#fff}" \
        "h1{font-size:1.55rem;margin:0 0 1rem}table{width:100%;border-collapse:collapse;table-layout:fixed}" \
        "th,td{text-align:left;overflow-wrap:anywhere;padding:.5rem;border-bottom:1px solid #c8d1dc}th{background:#edf1f7}" \
        "th:first-child{width:36%}" \
        "@media(max-width:520px){body{margin:.75rem}th,td{font-size:.875rem;padding:.375rem}th:first-child{width:32%}}"

      module_function

      def csv(headers, rows)
        ([headers] + rows).map { |row| row.map { |cell| csv_cell(cell) }.join(",") }.join("\n") + "\n"
      end

      def csv_cell(value)
        cell = value.to_s
        (cell =~ /[",\r\n]/) ? "\"" + cell.gsub('"', '""') + "\"" : cell
      end

      def markdown(title, headers, rows)
        lines = ([headers, headers.map { "---" }] + rows).map do |row|
          "| " + row.map { |cell| markdown_text(cell) }.join(" | ") + " |"
        end
        "# #{markdown_text(title)}\n\n" + lines.join("\n") + "\n"
      end

      def markdown_text(cell)
        xml(cell).tr("\r\n", " ").gsub(/[\\|`\[\]*_]/) { |character| "\\" + character }
      end

      def html(title, headers, rows)
        content = rows.empty? ? "<p>No files in this report.</p>" : html_table(headers, rows)
        heading = xml(title)
        "<!doctype html>\n<html lang=\"en\"><head><meta charset=\"utf-8\">" \
          "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">" \
          "<title>#{heading}</title><style>#{HTML_STYLE}</style></head>" \
          "<body><h1>#{heading}</h1>#{content}</body></html>\n"
      end

      def html_table(headers, rows)
        columns = headers.map { |cell| "<th scope=\"col\">#{xml(cell)}</th>" }.join
        body = rows.map { |row| "<tr>" + row.map { |cell| "<td>#{xml(cell)}</td>" }.join + "</tr>" }.join("\n")
        "<table><thead><tr>#{columns}</tr></thead><tbody>#{body}</tbody></table>"
      end

      def xml(value)
        CGI.escapeHTML(value.to_s.gsub(/[\x00-\x08\x0B\x0C\x0E-\x1F]/, ""))
      end
    end
  end
end
