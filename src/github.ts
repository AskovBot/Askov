export interface Issue {
  number: number;
  title: string;
  body: string | null;
  state: "open" | "closed";
  labels: { name: string }[];
  user: { login: string };
  comments: number;
  created_at: string;
  html_url: string;
  pull_request?: unknown;
}

export interface Comment {
  user: { login: string };
  body: string;
  created_at: string;
}

export interface RepoFile {
  content: string;
  sha: string;
}

export interface GitHubClientOptions {
  /**
   * Static token (personal access token). Either `token` or `getToken`
   * is required. When `getToken` is given it wins: the token is resolved
   * on every request, which is how GitHub App installation tokens
   * (short-lived, refreshed automatically) are used.
   */
  token?: string;
  getToken?: () => Promise<string>;
  baseUrl?: string;
  fetchImpl?: typeof fetch;
}

export class GitHubClient {
  private token: string | null;
  private getToken: (() => Promise<string>) | null;
  private baseUrl: string;
  private fetchImpl: typeof fetch;

  constructor(options: GitHubClientOptions) {
    if (options.token === undefined && options.getToken === undefined) {
      throw new Error("GitHubClient needs a token or a getToken provider.");
    }
    this.token = options.token ?? null;
    this.getToken = options.getToken ?? null;
    this.baseUrl = options.baseUrl ?? "https://api.github.com";
    this.fetchImpl = options.fetchImpl ?? fetch;
  }

  private async resolveToken(): Promise<string> {
    if (this.getToken !== null) return this.getToken();
    return this.token as string;
  }

  private async request(
    path: string,
    method: string,
    body?: unknown,
  ): Promise<{ status: number; data: unknown }> {
    const token = await this.resolveToken();
    const response = await this.fetchImpl(`${this.baseUrl}${path}`, {
      method,
      headers: {
        Accept: "application/vnd.github+json",
        Authorization: `Bearer ${token}`,
        "Content-Type": "application/json",
        "User-Agent": "askov",
        "X-GitHub-Api-Version": "2022-11-28",
      },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    const text = await response.text();
    const data = text === "" ? null : (JSON.parse(text) as unknown);
    return { status: response.status, data };
  }

  private async requestOrThrow(
    path: string,
    method: string,
    body?: unknown,
  ): Promise<unknown> {
    const { status, data } = await this.request(path, method, body);
    if (status < 200 || status >= 300) {
      const message =
        data && typeof data === "object" && "message" in data
          ? String((data as { message: unknown }).message)
          : `GitHub API error ${status}`;
      throw new Error(`GitHub API ${method} ${path} failed (${status}): ${message}`);
    }
    return data;
  }

  async getIssue(owner: string, repo: string, issueNumber: number): Promise<Issue> {
    return (await this.requestOrThrow(
      `/repos/${owner}/${repo}/issues/${issueNumber}`,
      "GET",
    )) as Issue;
  }

  async listComments(owner: string, repo: string, issueNumber: number): Promise<Comment[]> {
    return (await this.requestOrThrow(
      `/repos/${owner}/${repo}/issues/${issueNumber}/comments?per_page=100`,
      "GET",
    )) as Comment[];
  }

  async createComment(owner: string, repo: string, issueNumber: number, body: string): Promise<void> {
    await this.requestOrThrow(`/repos/${owner}/${repo}/issues/${issueNumber}/comments`, "POST", {
      body,
    });
  }

  async addLabels(owner: string, repo: string, issueNumber: number, labels: string[]): Promise<void> {
    await this.requestOrThrow(`/repos/${owner}/${repo}/issues/${issueNumber}/labels`, "POST", {
      labels,
    });
  }

  async closeIssue(owner: string, repo: string, issueNumber: number): Promise<void> {
    await this.requestOrThrow(`/repos/${owner}/${repo}/issues/${issueNumber}`, "PATCH", {
      state: "closed",
    });
  }

  /**
   * Read a file from a repository. Returns null when the file does not exist.
   * The content is returned decoded from base64.
   */
  async getFile(owner: string, repo: string, path: string): Promise<RepoFile | null> {
    const { status, data } = await this.request(
      `/repos/${owner}/${repo}/contents/${encodeURIComponent(path).replace(/%2F/g, "/")}`,
      "GET",
    );
    if (status === 404) return null;
    if (status < 200 || status >= 300) {
      const message =
        data && typeof data === "object" && "message" in data
          ? String((data as { message: unknown }).message)
          : `GitHub API error ${status}`;
      throw new Error(`GitHub API GET contents failed (${status}): ${message}`);
    }
    const file = data as { content?: string; sha?: string; type?: string };
    if (file.type !== "file" || typeof file.content !== "string") {
      throw new Error(`GitHub path ${path} is not a file`);
    }
    return {
      content: Buffer.from(file.content.replace(/\n/g, ""), "base64").toString("utf-8"),
      sha: file.sha ?? "",
    };
  }

  /**
   * Create a file in a repository. Throws when the file already exists
   * (use getFile first when that matters).
   */
  async createFile(
    owner: string,
    repo: string,
    path: string,
    content: string,
    message: string,
  ): Promise<void> {
    await this.requestOrThrow(`/repos/${owner}/${repo}/contents/${encodeURIComponent(path).replace(/%2F/g, "/")}`, "PUT", {
      message,
      content: Buffer.from(content, "utf-8").toString("base64"),
    });
  }
}
