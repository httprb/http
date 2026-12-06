# frozen_string_literal: true

require "test_helper"

class HTTPRedirectCookiesTest < Minitest::Test
  cover "HTTP::RedirectCookies*"

  def build_request(uri, cookie = nil)
    headers = cookie ? { "Cookie" => cookie } : {}
    HTTP::Request.new(verb: :get, uri: uri, headers: headers)
  end

  def build_response(uri, *set_cookies)
    HTTP::Response.new(status: 302, version: "1.1", headers: { "Set-Cookie" => set_cookies },
                       body: "", request: build_request(uri))
  end

  def cookie_header(cookies, uri, existing = nil)
    request = build_request(uri, existing)
    cookies.apply(request)
    request.headers["Cookie"]
  end

  def caller_cookies(cookie = "session=secret; theme=dark")
    HTTP::RedirectCookies.new(build_request("https://trusted.example/login", cookie))
  end

  def set_cookies(*set_cookies, from: "https://trusted.example/login")
    cookies = HTTP::RedirectCookies.new(build_request(from))
    cookies.store(build_response(from, *set_cookies))
    cookies
  end

  # caller cookies

  def test_sends_caller_cookies_to_another_path_on_the_same_origin
    assert_equal "session=secret; theme=dark", cookie_header(caller_cookies, "https://trusted.example/home")
  end

  def test_sends_caller_cookies_to_every_path_when_the_first_request_was_nested
    request = build_request("https://trusted.example/account/login", "session=secret")
    cookies = HTTP::RedirectCookies.new(request)

    assert_equal "session=secret", cookie_header(cookies, "https://trusted.example/home")
  end

  def test_sends_cookie_values_unquoted
    assert_equal "list=a,b", cookie_header(caller_cookies("list=a,b"), "https://trusted.example/home")
  end

  def test_does_not_send_caller_cookies_to_a_different_host
    assert_nil cookie_header(caller_cookies, "https://evil.test/")
  end

  def test_does_not_send_caller_cookies_to_a_subdomain
    assert_nil cookie_header(caller_cookies, "https://sub.trusted.example/")
  end

  def test_does_not_send_caller_cookies_to_a_different_port
    assert_nil cookie_header(caller_cookies, "https://trusted.example:8443/")
  end

  def test_does_not_send_caller_cookies_to_a_different_scheme
    assert_nil cookie_header(caller_cookies, "http://trusted.example/")
  end

  def test_does_not_send_caller_cookies_back_to_the_origin_after_leaving_it
    cookies = caller_cookies
    cookie_header(cookies, "https://evil.test/")

    assert_nil cookie_header(cookies, "https://trusted.example/delete-account")
  end

  def test_keeps_sending_caller_cookies_while_every_hop_stays_on_the_origin
    cookies = caller_cookies
    cookie_header(cookies, "https://trusted.example/a")

    assert_equal "session=secret; theme=dark", cookie_header(cookies, "https://trusted.example/b")
  end

  def test_sends_a_set_cookie_back_to_its_host_after_leaving_it
    cookies = caller_cookies("session=secret")
    cookies.store(build_response("https://trusted.example/login", "sid=1; Path=/"))
    cookie_header(cookies, "https://idp.test/")

    assert_equal "sid=1", cookie_header(cookies, "https://trusted.example/")
  end

  def test_sends_no_cookies_when_the_caller_supplied_none
    assert_nil cookie_header(caller_cookies(nil), "https://trusted.example/home")
  end

  def test_removes_a_cookie_header_already_on_a_cross_origin_request
    assert_nil cookie_header(caller_cookies, "https://evil.test/", "stale=1")
  end

  def test_replaces_a_cookie_header_already_on_the_request
    assert_equal "session=secret; theme=dark", cookie_header(caller_cookies, "https://trusted.example/", "stale=1")
  end

  # cookies set by responses

  def test_sends_a_set_cookie_back_to_its_host
    assert_equal "sid=1", cookie_header(set_cookies("sid=1; Path=/"), "https://trusted.example/next")
  end

  def test_sends_a_set_cookie_to_another_port_on_its_host
    assert_equal "sid=1", cookie_header(set_cookies("sid=1; Path=/"), "https://trusted.example:8443/")
  end

  def test_does_not_send_a_host_only_set_cookie_to_a_different_host
    assert_nil cookie_header(set_cookies("sid=1; Path=/; HttpOnly"), "https://evil.test/")
  end

  def test_does_not_send_a_host_only_set_cookie_to_a_subdomain
    assert_nil cookie_header(set_cookies("sid=1; Path=/"), "https://sub.trusted.example/")
  end

  def test_sends_a_domain_set_cookie_to_a_subdomain
    cookies = set_cookies("sid=1; Domain=trusted.example; Path=/")

    assert_equal "sid=1", cookie_header(cookies, "https://sub.trusted.example/")
  end

  def test_does_not_send_a_domain_set_cookie_to_a_different_host
    assert_nil cookie_header(set_cookies("sid=1; Domain=trusted.example; Path=/"), "https://evil.test/")
  end

  def test_does_not_send_a_set_cookie_outside_its_path
    assert_nil cookie_header(set_cookies("sid=1; Path=/admin"), "https://trusted.example/home")
  end

  def test_sends_a_set_cookie_within_its_path
    assert_equal "sid=1", cookie_header(set_cookies("sid=1; Path=/admin"), "https://trusted.example/admin/users")
  end

  def test_does_not_send_a_secure_set_cookie_over_plain_http
    assert_nil cookie_header(set_cookies("sid=1; Secure; Path=/"), "http://trusted.example/")
  end

  def test_sends_a_non_secure_set_cookie_over_plain_http_to_its_host
    assert_equal "sid=1", cookie_header(set_cookies("sid=1; Path=/"), "http://trusted.example/")
  end

  def test_does_not_send_a_cookie_set_by_another_host_to_the_original_host
    cookies = caller_cookies(nil)
    cookies.store(build_response("https://evil.test/", "planted=1; Path=/"))

    assert_nil cookie_header(cookies, "https://trusted.example/")
  end

  def test_sends_cookies_from_every_hop_that_apply
    cookies = set_cookies("first=1; Path=/")
    cookies.store(build_response("https://trusted.example/next", "second=2; Path=/"))

    assert_equal "first=1; second=2", cookie_header(cookies, "https://trusted.example/")
  end

  def test_deletes_a_cookie_set_with_an_empty_value
    cookies = set_cookies("sid=1; Path=/")
    cookies.store(build_response("https://trusted.example/next", "sid=; Path=/"))

    assert_nil cookie_header(cookies, "https://trusted.example/")
  end

  # caller cookies replaced by responses

  def test_a_set_cookie_replaces_a_caller_cookie_of_the_same_name
    cookies = caller_cookies("session=old")
    cookies.store(build_response("https://trusted.example/login", "session=new; Path=/"))

    assert_equal "session=new", cookie_header(cookies, "https://trusted.example/")
  end

  def test_a_replaced_caller_cookie_follows_set_cookie_rules
    cookies = caller_cookies("session=old")
    cookies.store(build_response("https://trusted.example/login", "session=new; Path=/"))

    assert_equal "session=new", cookie_header(cookies, "https://trusted.example:8443/")
  end

  def test_a_set_cookie_deletes_a_caller_cookie
    cookies = caller_cookies("session=old")
    cookies.store(build_response("https://trusted.example/login", "session=; Path=/"))

    assert_nil cookie_header(cookies, "https://trusted.example/")
  end

  def test_sends_only_set_cookies_to_another_port_when_caller_cookies_are_present
    cookies = caller_cookies("session=secret")
    cookies.store(build_response("https://trusted.example/login", "sid=1; Path=/"))

    assert_equal "sid=1", cookie_header(cookies, "https://trusted.example:8443/")
  end
end
