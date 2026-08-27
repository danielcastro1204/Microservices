import http from "k6/http";
import { check, sleep } from "k6";

export const options = {
  vus: Number(__ENV.VUS || 20),
  duration: __ENV.DURATION || "2m",
  thresholds: {
    http_req_failed: ["rate<0.05"],
    http_req_duration: ["p(95)<1200"],
  },
};

const BASE_URL = __ENV.BASE_URL || "http://172.28.226.91:30080";
const USERNAME = __ENV.USERNAME || "admin";
const PASSWORD = __ENV.PASSWORD || "admin";

export function setup() {
  const loginRes = http.post(
    `${BASE_URL}/login`,
    JSON.stringify({ username: USERNAME, password: PASSWORD }),
    { headers: { "Content-Type": "application/json" } }
  );

  check(loginRes, {
    "login status 200": (r) => r.status === 200,
    "login has token": (r) => !!r.json("accessToken"),
  });

  return { token: loginRes.json("accessToken") };
}

export default function (data) {
  const headers = {
    headers: {
      Authorization: `Bearer ${data.token}`,
      "Content-Type": "application/json",
    },
  };

  const listRes = http.get(`${BASE_URL}/todos`, headers);
  check(listRes, {
    "list todos ok": (r) => r.status === 200,
  });

  const payload = JSON.stringify({
    content: `tarea-k6-${__VU}-${Date.now()}`,
  });

  const createRes = http.post(`${BASE_URL}/todos`, payload, headers);
  check(createRes, {
    "create todo ok": (r) => r.status === 200 || r.status === 201,
  });

  try {
    const todoId = createRes.json("id");
    if (todoId) {
      const delRes = http.del(`${BASE_URL}/todos/${todoId}`, null, headers);
      check(delRes, {
        "delete todo ok": (r) => r.status === 200 || r.status === 204,
      });
    }
  } catch (e) {
    // El endpoint puede no devolver JSON con id; seguimos con la carga de forma resiliente.
  }

  sleep(1);
}
